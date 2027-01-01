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
  (* D1740 Ai_core four-hundred-tenth
     deep boundary remainder: rotation D1737
     Ai_core four-hundred-ninth/D1738
     Provider_openai four-hundred-ninth/D1739
     Provider_gemini four-hundred-ninth, this
     Ai_core four-hundred-tenth, next
     D1741 Provider_openai four-hundred-tenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1737-D1739 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with four
     hundred and nine prior faces still has
     a full remainder (167/256 values differ
     from D1737 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1737 with
     1740/3480 values (gen1740 flips 190/190
     gen575 pairs reverse b->a, opposite D1737
     base direction, same base as D1734;
     pair142 forward exception
     per D1737 state,
     illegal-backslash spelling
     normalized x1 value-preserving,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/backslash/n/t/u/x,
     tier missing measured forward-noexc
     188, forward+single best 187 pair0,
     reverse-noexc 1,
     reverse+single best 0 pair142,
     forward-adjusted-noexc 188,
     forward-adjusted+single best 187
     pair0, unique zero tier rev+exc,
     no no-exception zero tier,
     see gen1740.py):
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
  (let module A1740 = Ai_core in
   let module M1740 = Ai_core.Media in
   let module C1740 = Ai_core.Cache_policy in
   let js1740 = Json.to_string in
   let parse1740 s1740 =
     match Json.parse s1740 with Ok j1740 -> j1740 | Error _ -> failwith s1740
   in
   let b1740 = string_of_bool in
   let mjs1740 =
     let rec go1740 = function
       | Message.Null -> "null"
       | Message.Bool x1740 -> string_of_bool x1740
       | Message.Int i1740 -> string_of_int i1740
       | Message.Float f1740 -> string_of_float f1740
       | Message.String s1740 -> "\"" ^ s1740 ^ "\""
       | Message.Array xs1740 ->
           "[" ^ String.concat "," (List.map go1740 xs1740) ^ "]"
       | Message.Object fs1740 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1740, v1740) -> "\"" ^ k1740 ^ "\":" ^ go1740 v1740) fs1740)
           ^ "}"
     in
     go1740
   in
   let fo1740 = function None -> "None" | Some f1740 -> string_of_float f1740 in
   let hex1740 s1740 =
     String.concat ""
       (List.init (String.length s1740)
          (fun i1740 -> Printf.sprintf "%02x" (Char.code s1740.[i1740])))
   in
   let collected1740 = ref [] in
   let p1740 _label1740 v1740 = collected1740 := v1740 :: !collected1740 in
  (
  (* token *)
  p1740 "sub zero neg" (fo1740 (A1740.subtract_tokens (Some (-1740.)) (Some 1740.)));
  p1740 "sub inf neginf" (fo1740 (A1740.subtract_tokens (Some infinity) (Some infinity)));
  p1740 "sub nan" (fo1740 (A1740.subtract_tokens (Some 1740.) (Some nan)));
  p1740 "sub tiny" (fo1740 (A1740.subtract_tokens (Some 1740.5) (Some 3480.)));
  p1740 "sum frac pair" (fo1740 (A1740.sum_tokens [Some 1.740; Some 0.431; Some (-1.)]));
  p1740 "sum big" (fo1740 (A1740.sum_tokens [Some 1e308; Some (-1e308)]));
  p1740 "sum two none" (fo1740 (A1740.sum_tokens [None; Some 1740.; None]));
  p1740 "sum cancel" (fo1740 (A1740.sum_tokens [Some (-1740.); Some 1740.; Some 0.5]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1740 "visible neg o" (string_of_float (A1740.visible_output_tokens (usage (Some 5220.) (Some 1740.))));
  p1740 "visible r half" (string_of_float (A1740.visible_output_tokens (usage (Some 0.) (Some (-1740.)))));
  p1740 "visible neg pos r" (string_of_float (A1740.visible_output_tokens (usage None (Some 1740.))));
  p1740 "visible none r" (string_of_float (A1740.visible_output_tokens (usage (Some (-3480.)) (Some (-1740.)))));
  (* tool result *)
  p1740 "trv text type" (js1740 (A1740.tool_result_value ~result_type:"json" (Json.Array [])));
  p1740 "trv default type" (js1740 (A1740.tool_result_value (Json.Object [("a1740", Json.Bool true)])));
  p1740 "trv empty type" (js1740 (A1740.tool_result_value ~result_type:"content" (Json.String "x1740")));
  p1740 "trv caps error" (js1740 (A1740.tool_result_value ~result_type:"Error" (Json.Number "1740")));
  List.iter (fun s -> p1740 ("is_trv2 "^s) (b1740 (A1740.is_tool_result_value (parse1740 s))))
    [{|{"type":"error","value":1740}|}; {|{"type":"json","value":null}|};
     {|{"type":"content","value":"1740"}|}; {|{"type":"content","value":[{"type":"file","id":"f1740"}]}|};
     {|{"type":"content","value":[{"type":"text","text":1740}]}|};
     {|{"type":1740,"value":"x"}|};
     {|[]|}; {|"x1740"|}; {|{"value":1740}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1740 ("san2 "^l) (hex1740 (A1740.sanitize_surrogates s)))
    [("f5","\xf5\x88\x98\xa0");("ed a0 trunc","\xed\xa0");("c0 af","\xc0\xaf");
     ("e1 80 80","\xe1\x80\x80");("f4 90 over","\xf4\x90\x80\x80");
     ("pair max","\xed\xaf\xbf\xed\xbf\xbf");("low high","a\xed\xb0\x80\xed\xa0\x80b");
     ("tab nul","y1740\t\x00x");("del bs","\x7f\x08");("snow","\xe2\x9d\x84")];
  p1740 "sanjson str top" (js1740 (A1740.sanitize_json (Json.String "\xed\xa0\x80b1740")));
  p1740 "sanjson key surrogate" (js1740 (A1740.sanitize_json (Json.Object [("\xed\xb0\x80k1740",Json.Number "3480")])));
  p1740 "sanjson nested arr" (js1740 (A1740.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1740",Json.Array [Json.Object [("c1740",Json.String "1740\xed\xa0\x80")]])]])])));
  (* allow *)
  p1740 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1740.Allow.all land lnot A1740.Allow.atom) (A1740.Allow.atom land A1740.Allow.collection) (A1740.Allow.special lor A1740.Allow.bool) 1740 (A1740.Allow.neg_infinity lor A1740.Allow.infinity) (A1740.Allow.obj land A1740.Allow.arr) (A1740.Allow.str land A1740.Allow.bool) (A1740.Allow.num lor A1740.Allow.obj));
  (* repair *)
  List.iter (fun s -> p1740 ("repair2 "^String.escaped s) (String.escaped (A1740.repair_json s)))
    [{|{"j":[1740,],}|}; "{'k':3480}"; {|"\ud800\udc00"|}; {|"\u1740x"|}; "\"a\\fb\"";
     "[null,true,]"];
  (* parse_partial *)
  let pp ?allow s = try js1740 (match allow with None -> A1740.parse_partial s | Some a -> A1740.parse_partial ~allow:a s)
    with A1740.Partial_json m -> "Partial:"^m | A1740.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1740 ("pp2 "^String.escaped s) (pp s))
    ["0b1740"; "[1740,3480}"; {|{"a":1740]|}; "\"x1740\"y"; "[1740;3480]"; "nul1740"; "tru1740"; "fals1740";
     "[1740.]"; "-.1740"; "1740e-"; "1740."; "\"s1740"; "[1740,3480,]"; {|{a:1740}|};
     "[1740e-999]"; "\n [ 1740 ] \n"];
  p1740 "pp allow num str2" (pp ~allow:A1740.Allow.num "\"s1740\"");
  p1740 "pp allow str num2" (pp ~allow:A1740.Allow.str "1740");
  p1740 "pp allow arr obj2" (pp ~allow:A1740.Allow.arr "true");
  p1740 "pp allow obj arr2" (pp ~allow:A1740.Allow.obj "[1740]");
  p1740 "pp allow inf neg2" (pp ~allow:A1740.Allow.infinity "Infinity");
  p1740 "pp allow neginf pos2" (pp ~allow:A1740.Allow.neg_infinity "-Infinity");
  p1740 "pp allow zero arr2" (pp ~allow:0 "1740");
  p1740 "pp allow atom arr2" (pp ~allow:A1740.Allow.atom "[1740]");
  (* merge *)
  p1740 "merge patch scalar over obj" (js1740 (A1740.merge_json (parse1740 {|{"a":{"b":1740,"c":3480}}|}) (parse1740 {|{"a":3480}|})));
  p1740 "merge arr over arr" (js1740 (A1740.merge_json (parse1740 {|{"a":[1740,3480]}|}) (parse1740 {|{"a":[3480]}|})));
  p1740 "merge empty obj patch" (js1740 (A1740.merge_json (parse1740 {|{"a":1740,"b":3480}|}) (parse1740 {|{"c":5220}|})));
  p1740 "merge null base" (js1740 (A1740.merge_json (Json.Array [Json.Number "1740"]) (parse1740 {|{"a":1740}|})));
  p1740 "merge deep keep sibling" (js1740 (A1740.merge_json (parse1740 {|{"a":{"b":{"d":1740},"c":3480}}|}) (parse1740 {|{"a":{"b":{"d":3480}}}|})));
  p1740 "merge when in patch only" (js1740 (A1740.merge_json (parse1740 {|{"a":1740}|}) (parse1740 {|{"when":{"x":1740},"a":3480}|})));
  p1740 "merge num base obj patch" (js1740 (A1740.merge_json (Json.Number "1740") (parse1740 {|{"a":1740}|})));
  (* cost_matches *)
  let cm w facts = match A1740.cost_matches (parse1740 w) facts with None -> "None" | Some v -> b1740 v in
  p1740 "cm any empty2" (cm {|{"all":[]}|} []);
  p1740 "cm all both true" (cm {|{"all":[{"x":{"equals":1740}},{"y":{"equals":3480}}]}|} [("x",A1740.Fact_number 1740.);("y",A1740.Fact_number 3480.)]);
  p1740 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1740}},{"y":{"equals":3480}}]}|} [("x",A1740.Fact_number 1740.)]);
  p1740 "cm not missing" (cm {|{"not":{"x":{"equals":1740}}}|} []);
  p1740 "cm not scalar" (cm {|{"not":1740}|} []);
  p1740 "cm gt inf bound" (cm {|{"x":{"gt":-1e999}}|} [("x",A1740.Fact_number 1740.)]);
  p1740 "cm equals num vs str" (cm {|{"x":{"equals":"s1740"}}|} [("x",A1740.Fact_number 1740.)]);
  p1740 "cm in nums" (cm {|{"x":{"in":["a1740","b1740"]}}|} [("x",A1740.Fact_string "c1740")]);
  p1740 "cm lt str bound" (cm {|{"x":{"lt":"3480"}}|} [("x",A1740.Fact_number 1740.)]);
  p1740 "cm gte eq bound" (cm {|{"x":{"gte":3480}}|} [("x",A1740.Fact_number 3480.)]);
  p1740 "cm lte over" (cm {|{"x":{"lte":1740}}|} [("x",A1740.Fact_number 3480.)]);
  p1740 "cm unknown key cond" (cm {|{"x":{"between":1740}}|} [("x",A1740.Fact_number 3480.)]);
  (* override/factor *)
  p1740 "override overrides null" (js1740 (A1740.cost_override (parse1740 {|{"price":1740,"overrides":"x1740"}|}) []));
  p1740 "override string item" (js1740 (A1740.cost_override (parse1740 {|{"price":1740,"overrides":[1740]}|}) []));
  p1740 "override no when match" (js1740 (A1740.cost_override (parse1740 {|{"price":1740,"overrides":[{"price":3480},{"when":{},"price":5220}]}|}) []));
  p1740 "override when missing fact" (js1740 (A1740.cost_override (parse1740 {|{"price":1740,"overrides":[{"when":{"x":{"equals":1740}},"price":3480},{"price":5220}]}|}) [("x",A1740.Fact_number 1740.)]));
  let cf f path = string_of_float (A1740.cost_factor_at (parse1740 f) path) in
  p1740 "cf bool leaf" (cf {|{"a":true}|} ["a"]);
  p1740 "cf deep num" (cf {|{"a":{"b":3480}}|} ["a";"b";"c"]);
  p1740 "cf scalar mid path" (cf {|{"a":[1740]}|} ["a";"b"]);
  p1740 "cf numeric string" (cf {|{"a":"1740.5x"}|} ["a"]);
  p1740 "cf empty path obj" (cf {|{"a":1740}|} []);
  p1740 "cf arr leaf" (cf {|{"a":[1740,3480]}|} ["a"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1740.estimate_cost (parse1740 cost) u facts) in
  let u = A1740.empty_cost_usage in
  p1740 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 3480.; cache_read_input_tokens=Some 1740.} []);
  p1740 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some (-1740.)} []);
  p1740 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 3480.; reasoning_tokens=Some 1740.} []);
  p1740 "est websearch zero" (est {|{"webSearch":{"price":1740}}|} {u with web_searches=Some 0.} []);
  p1740 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1740}]}|}
    {u with input_tokens=Some 1740.} [("x",A1740.Fact_number 2.)]);
  p1740 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1740}}}|} {u with media=[("audio","input",[("minutes",3480.)])]} []);
  p1740 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 3480000.; input_tokens=Some 3480.} []);
  p1740 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some nan} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1740.Fact_string s->s|A1740.Fact_number n->string_of_float n|A1740.Fact_bool x->b1740 x))
    (A1740.cost_facts ~usage:usg ~body:(parse1740 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1740 "facts tier string" (facts {|{"service_tier":"priority1740","speed":"slow1740"}|} Turn.empty_usage None);
  p1740 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1740h"));
  p1740 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 3480.; cacheReadInputTokens=Some 1740.} None);
  p1740 "trim no slash" (String.escaped (A1740.trim_base_url "http://h1740/api"));
  p1740 "trim empty" (String.escaped (A1740.trim_base_url ""));
  p1740 "encode reserved" (A1740.encode_uri_component "a/b?c#d");
  p1740 "encode tilde bang" (A1740.encode_uri_component "~1740._-");
  p1740 "encode space pct" (A1740.encode_uri_component "x y%z1740");
  List.iter (fun s -> p1740 ("valid2 "^s) (b1740 (A1740.valid_url s)))
    ["https://h1740:443/x"; "ws://h/x1740"; "http://h/%zz"; "http://-h1740";
     "https://h/p?1740"; "http://[::1]:1740"; "http://h:1740x"; "http://h..1740"];
  p1740 "query append second" (A1740.apply_query "http://h/p?x=1740#frag" [("z",[""])]);
  p1740 "query empty val" (A1740.apply_query "http://h/p" [("b",["v1740"])]);
  p1740 "query dup keys list" (A1740.apply_query "http://h/p?a=0&a=1" [("a",["1740"]);("b",["3480"])]);
  p1740 "query multi vals2" (A1740.apply_query "http://h/p" [("a",["1740";"3480"]);("b",[])]);
  p1740 "render slash path" (match A1740.endpoint_render ~base_url:"http://h/api" ~path:"/v1740" () with Ok s->s|Error e->e);
  p1740 "render query list" (match A1740.endpoint_render ~base_url:"http://h" ~path:"/v1740/" ~query:[("a",["1740";"3480"])] () with Ok s->s|Error e->e);
  p1740 "render no base path" (match A1740.endpoint_render ~path:"" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1740.history_message = { role; content } in
  let call id name ns pe = A1740.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1740.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1740.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1740.History_text t -> "text:"^t | A1740.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1740.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1740 r.result | A1740.History_file j -> "file:"^js1740 j) m.content)^"]") msgs) in
  let txt v = parse1740 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1740 "norm call result same msg" (show (A1740.normalize_tool_history [msg "user" [A1740.History_text "first1740"]; msg "assistant" [call "c1740" "f1740" None false];
    msg "tool" [res "c1740" "f1740" None false (txt "ok1740")]]));
  p1740 "norm pe call only" (show (A1740.normalize_tool_history [msg "assistant" [call "1740" "h1740" None true]; msg "tool" [res "1740" "h1740" None true (txt "ok1740")]]));
  p1740 "norm dup result" (show (A1740.normalize_tool_history [msg "assistant" [call "1740" "f" None false; call "3480" "g" None false];
    msg "tool" [res "1740" "f" None false (txt "a1740"); res "3480" "g" None false (txt "dup1740")]]));
  p1740 "norm system only" (show (A1740.normalize_tool_history [msg "developer" [A1740.History_text "dev1740"]]));
  p1740 "norm file part" (show (A1740.normalize_tool_history [msg "user" [A1740.History_file (parse1740 {|{"uri":"u1740.pdf","mime":"application/pdf"}|})]]));
  p1740 "norm ns mismatch" (show (A1740.normalize_tool_history [msg "assistant" [call "1740" "f" (Some "a1740") false];
    msg "tool" [res "1740" "f" (Some "b1740") false (txt "x1740")]]));
  p1740 "norm assistant mid" (show (A1740.normalize_tool_history [msg "user" [A1740.History_text "mid1740"]; msg "tool" [res "1740" "f" None false (txt "x1740")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1740.Fold_text t -> "T:"^t.text | A1740.Fold_reasoning r -> "R:"^r.text
    | A1740.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1740.Fold_tool_result r -> "Res:"^r.id
    | A1740.Fold_compaction c -> "Comp:"^c.provider) (A1740.fold_content st)) in
  let fold evs = let st = A1740.fold_empty () in List.iter (fun e -> ignore (A1740.fold_reduce st e)) evs; st in
  p1740 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1740";text="a1740";native=None};
    Turn.Reasoning_delta{id="1740";text="r1740";native=None}; Turn.Text_delta{id="1740";text="b1740";native=None}]));
  p1740 "fold complete stop" (match A1740.fold_complete (fold [Turn.Text_delta{id="1";text="yo1740";native=None};
    Turn.Text_delta{id="2";text="more1740";native=None}]) with Some _ -> "some" | None -> "none");
  p1740 "fold partial reasoning" (match A1740.partial_of_fold (fold [Turn.Text_delta{id="1740";text="part1740";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1740 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1740a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1740a";name="g1740";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1740.fold_tool_call) -> c.id) (A1740.fold_tool_calls st)));
  p1740 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=Some "ghost1740";native=None}]));
  p1740 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=Some "fin1740";native=None}; Turn.Text_delta{id="1";text="b1740";native=None}]));
  p1740 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=Some "r1740";native=None}]));
  (* secret/auth *)
  let module Au1740 = A1740.Auth in
  p1740 "secret placeholder2" (b1740 (A1740.Secret.is_placeholder (A1740.Secret.make "changeme1740")) ^ b1740 (A1740.Secret.is_placeholder (A1740.Secret.make "1740"))
    ^ A1740.Secret.to_string (A1740.Secret.make "sk-real") ^ js1740 (A1740.Secret.to_json (A1740.Secret.make "sk-real")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1740.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1740 "auth get header exact" (match Au1740.get_header [("X-A","1740");("x-a","3480")] "X-A" with Some v -> v | None -> "none");
  p1740 "auth set replace dup" (hdrs (Au1740.set_header [("X-A","1740");("x-a","3480")] "X-C" "5220"));
  p1740 "auth remove exact" (hdrs (Au1740.remove_header [("X-A","1740");("X-B","3480")] "X-A"));
  p1740 "auth bearer value" (apply (Au1740.bearer " ") []);
  p1740 "auth header empty name" (apply (Au1740.header "" "v1740") []);
  p1740 "auth api_key env first" (apply (Au1740.from_authentication ~env:(fun n -> if n="K1" then Some "v1740" else None) (Au1740.api_key ["K1";"K2"]) None) []);
  p1740 "auth api_key env none" (apply (Au1740.from_authentication ~env:(fun _ -> Some "env1740") (Au1740.api_key ["K1740"]) (Some None)) []);
  p1740 "auth api_key explicit none" (apply (Au1740.from_authentication ~env:(fun _ -> Some "env1740") (Au1740.api_key ["K"]) (Some (Some ""))) []);
  p1740 "auth custom error" (apply (Au1740.custom (fun _ -> Error (Au1740.missing ""))) [("a1740","b1740")]);
  p1740 "auth and_then both ok" (apply (Au1740.and_then (Au1740.header "a" "1740") (Au1740.header "b" "3480")) []);
  p1740 "auth or_else second" (apply (Au1740.or_else (Au1740.header "b" "1740") (Au1740.header "c" "3480")) []);
  p1740 "auth to_ai_error named" (let (t,m) = Au1740.to_ai_error (Au1740.missing "") in t^":"^m);
  p1740 "auth config env set" (apply (Au1740.credential_bearer (Au1740.config ~env:(fun _ -> None) "K1740")) []);
  (* media *)
  p1740 "kind forms4" (String.concat "," (List.map M1740.kind_of ["image/gif";"audio/mpeg";"video/mp4";"application/pdf";"text/plain";"image/png "]));
  List.iter (fun (l,s) -> p1740 ("detect2 "^l) (match M1740.detect_media_type s with Some t -> t | None -> "none"))
    [("gif89","GIF89a");("riff webp","RIFF\x00\x00\x00\x00WEBP");("pdf1740","%PDF-1.7");
     ("png sig","\x89PNG");("mp3 sig","ID3")];
  List.iter (fun s -> p1740 ("ext2 "^s) (match M1740.media_type_extension s with Some t -> t | None -> "none"))
    ["image/jpeg";"audio/mpeg";"video/mp4";"application/pdf";"image/svg+xml"];
  p1740 "filetype upper ext" (match M1740.file_media_type "junk1740" "photo1740.JPG" with Some t -> t | None -> "none");
  p1740 "filetype dotfile" (match M1740.file_media_type "junk1740" ".png" with Some t -> t | None -> "none");
  let asset a = a.M1740.media_type ^ "|" ^ (match a.M1740.source with M1740.Bytes r -> "bytes:"^hex1740 r.data | M1740.Base64 r -> "b64:"^r.data | M1740.Url r -> "url:"^r.url | M1740.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1740.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1740 ("dataurl4 "^s) (tryasset (fun () -> M1740.from_data_url s)))
    ["data:image/jpeg;base64,/9j/1740"; "data:audio/mpeg;base64,SUQz";
     "data:image/png;base64,QQ"; "data:text/plain,hi1740"];
  p1740 "parse data url b64" (match M1740.parse_data_url "data:image/png;base64,QQ==" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1740 ("isb64d "^String.escaped s) (b1740 (M1740.is_base64 s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ==
"; "+/8="];
  List.iter (fun s -> p1740 ("decodeheadd "^String.escaped s) (hex1740 (M1740.base64_decode_head s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ"];
  p1740 "b64 encode3" (String.concat "," (List.map M1740.base64_encode ["x"; "xy"; "xyz"; "\xff\xfe"; "1740"]));
  p1740 "make string url" (tryasset (fun () -> M1740.make (M1740.String_input "https://h/x1740.png")));
  p1740 "make bytes png" (tryasset (fun () -> M1740.make (M1740.Bytes_input "\x89PNG1740")));
  p1740 "image data url" (tryasset (fun () -> M1740.image (M1740.String_input "https://h/x1740.gif")));
  p1740 "inline bytes2" (match M1740.inline (M1740.bytes ~media_type:"image/jpeg" "\xff\xd8") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1740 "inline url" (match M1740.inline (M1740.url ~media_type:"image/png" "https://h/i1740.png") with Some _ -> "some" | None -> "none");
  p1740 "is_image forms2" (String.concat "," (List.map (fun mt -> b1740 (M1740.is_image_asset (M1740.url ~media_type:mt "http://h")))
    ["image/gif";"image/png";"video/mp4";"text/plain"]));
  p1740 "source b64 json" (js1740 (M1740.source_to_json (M1740.Bytes {data="";media_type="image/png"})));
  p1740 "source ref json" (js1740 (M1740.source_to_json (M1740.Url {url="https://h/y1740.png";media_type=None;expires_at=None})));
  p1740 "source of json ref" (match M1740.source_of_json (parse1740 {|{"type":"ref","provider":"google","id":"f1740"}|}) with Some s -> js1740 (M1740.source_to_json s) | None -> "none");
  p1740 "asset json plain" (js1740 (M1740.asset_to_json (M1740.url ~media_type:"image/png" "https://h/a1740.png")));
  p1740 "local https ok" (match M1740.local_file_rejection (M1740.url "https://h/x1740.png") with Some m -> m | None -> "none");
  p1740 "expires set" (fo1740 (M1740.expires_at (M1740.url "https://h/x")));
  p1740 "from tool file https" (asset (M1740.from_tool_file ~uri:"https://h/t1740.png" ~mime:"image/png"));
  (* cache *)
  let expl e = match e with C1740.No_explicit -> "none" | C1740.Explicit_all -> "all" | C1740.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1740 ("gateway4 "^s) (expl (C1740.gateway_cache s)))
    ["anthropic/claude-1740"; "openai/gpt-1740"; "google/gemini-1740"; "mistral/x1740"; "groq/x1740"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1740.r_tools r.C1740.r_system
    (match r.C1740.r_messages with None -> "none" | Some C1740.Latest_user_message -> "user" | Some C1740.Latest_assistant -> "asst" | Some (C1740.Tail n) -> "tail"^string_of_int n) in
  p1740 "resolve object tail" (resolved (C1740.resolve (Some (C1740.Object {tools=Some true;system=Some true;messages=Some (Some (C1740.Tail 3));ttl=Some "5m"}))));
  p1740 "resolve object none-msg" (resolved (C1740.resolve (Some (C1740.Object {tools=Some true;system=Some true;messages=Some (Some C1740.Latest_user_message);ttl=Some "1h"}))));
  p1740 "resolve absent" (resolved (C1740.resolve (Some (C1740.Object {tools=None;system=None;messages=None;ttl=None}))));
  p1740 "select no-explicit auto" (resolved (C1740.select_policy C1740.Explicit_all None));
  p1740 "select targets auto2" (resolved (C1740.select_policy (C1740.Explicit_targets {targets=["tools"];max_breakpoints=Some 2}) None));
  let part kind cache : C1740.part = { kind; cache } in
  let hint ttl : C1740.hint = { ttl } in
  let req tools system messages cache explicit : C1740.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1740:C1740.part) = p1740.kind^(match p1740.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1740.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1740.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1740.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1740.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1740.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1740.messages)^"]" in
  let msgc role kinds : C1740.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1740 "cache auto tools sys" (showreq (C1740.apply (req [C1740.Namespace{name="ns1740";tools=[C1740.Tool{name="a1740";cache=None}]};C1740.Tool{name="b1740";cache=None}]
    [part "text" None] [msgc "assistant" ["text"]; msgc "user" ["image"]] (Some C1740.Auto) C1740.Explicit_all)));
  p1740 "cache manual tool hint2" (showreq (C1740.with_manual (req [C1740.Tool{name="t1740";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1740.Explicit_all)
    {C1740.tool_hints=[(0,hint None)];system_hints=[];message_hints=[((0,0),hint (Some "5m"))]}));
  p1740 "cache manual mixed oob" (showreq (C1740.with_manual (req [] [] [] None C1740.Explicit_all)
    {C1740.tool_hints=[(1740,hint None)];system_hints=[(-1,hint None)];message_hints=[((1740,0),hint None)]}));
  p1740 "breakpoints cap0" (let bp = C1740.new_breakpoints ~cap:1 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1740.max_breakpoints);
  p1740 "cache control hint5m" (let bp = C1740.new_breakpoints () in
    match C1740.cache_control bp (Some (hint None)) with Some j -> mjs1740 j | None -> "none");
  p1740 "cache control drain" (let bp = C1740.new_breakpoints ~cap:1 () in
    let first = C1740.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1740.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1740 "places none policy" (b1740 (C1740.places_markers (req [] [] [] (Some C1740.Auto) C1740.Explicit_all)));
  p1740 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1740 v) (C1740.openai_ttl_fields C1740.Explicit_all (Some (C1740.Object {tools=None;system=None;messages=None;ttl=Some "5m"})))));
  p1740 "manual of applied2" (let r = C1740.apply (req [C1740.Tool{name="t1740";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1740.Auto) C1740.Explicit_all) in
    let m = C1740.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1740 "partial to json2" (js1740 (A1740.partial_to_json {A1740.text="hi1740"}));
  p1740 "partial of json text" (match A1740.partial_of_json (parse1740 {|{"text":"","extra":1740}|}) with Some x -> x.text | None -> "none");
  p1740 "partial of json scalar" (match A1740.partial_of_json (parse1740 {|{"text":null}|}) with Some x -> x.text | None -> "none");
  p1740 "with partial set" (let e = {A1740.reason_tag="Y1740";message="m1740";partial=None} in
    match (A1740.with_partial e (Some {A1740.text="new1740"})).partial with Some x -> x.text | None -> "none");
  p1740 "with partial keep" (let e = {A1740.reason_tag="Y1740";message="m1740";partial=Some {A1740.text="old1740"}} in
    match (A1740.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1740 = A1740.Extraction in
  p1740 "ext consts2" (E1740.provider ^ "|" ^ E1740.route_name ^ "|" ^ string_of_int (List.length E1740.answer_types));
  p1740 "ext endpoint plain" (E1740.endpoint_path "a/b/c1740" ^ "|" ^ E1740.endpoint_path "/");
  p1740 "ext body plain" (js1740 (E1740.body ~model_id:"m1740" ~input:"input1740" ~fields:[("h1740", parse1740 {|{"type":"text"}|});("i1740", parse1740 {|{"type":"list"}|})] ()));
  p1740 "ext validate bogus" (match E1740.validate_fields [("f1740", parse1740 {|{"type":"text"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1740 "ext is answer3" (String.concat "," (List.map (fun t -> b1740 (E1740.is_answer_type t)) ["text";"number";"date";"list"]));
  let dec t s = match E1740.decode_answer t (parse1740 s) with Ok j -> js1740 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1740 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":"x1740"}|}); ("number",{|{"value":1740.5}|});
     ("date",{|{"value":"2027-01-01"}|}); ("list",{|{"value":[1740]}|});
     ("estimate",{|{"value":1740}|}); ("boolean",{|{"value":true}|})];
  let resp fields env = match E1740.decode_response ~fields (parse1740 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1740 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1740 u.inputTokens^"/"^fo1740 u.outputTokens^"/"^fo1740 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1740 "ext resp two fields" (resp [("f",parse1740 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1740"}},"usage":{"inputTokens":1740,"outputTokens":3480,"totalTokens":5220}}}|});
  p1740 "ext resp extra answer" (resp [("f",parse1740 {|{"type":"text"}|})]
    {|{"result":{"answers":{"g":{"value":"x1740"}}}}|});
  p1740 "ext resp empty env" (resp [("f",parse1740 {|{"type":"text"}|})] {|{}|});
  (* compaction *)
  let module Cp1740 = A1740.Compaction in
  p1740 "comp part full" (match Cp1740.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1740");("id",Message.String "i1740");("encrypted",Message.String "enc1740")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1740 "comp part summary only2" (match Cp1740.part_of_json (Message.Object [("provider",Message.String "p1740")]) with
    Some c -> c.provider | None -> "none");
  p1740 "comp part null" (match Cp1740.part_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1740 "comp resp with usage" (match Cp1740.response_of_json (Message.Object [("replacement",Message.Array [Message.Object [("type",Message.String "text")]]);("usage",Message.Object [("inputTokens",Message.Int 3480)])]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1740 (u <> None) | None -> "none");
  p1740 "comp resp scalar" (match Cp1740.response_of_json (Message.Object []) with
    Some _ -> "some" | None -> "none");
  p1740 "comp can forms2" (String.concat "," (List.map (fun m -> b1740 (Cp1740.can_compact ?mechanism:m Cp1740.no_compact_api))
    [Some "trigger"; Some "auto1740"; None]));
  p1740 "comp unsupported trigger2" (match Cp1740.unsupported_compaction ~provider:"p1740" ~route:"r1740" ~mechanism:"trigger1740" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1740 "comp unsupported endpoint2" (match Cp1740.unsupported_compaction ~provider:"p1740" ~route:"r1740" ~mechanism:"auto1740" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1740 = A1740.Request_encoding in
  p1740 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1740.of_string s with Some e -> Re1740.to_string e | None -> "none")
    ["gzip";"zstd";"BR";"none1740"]));
  p1740 "enc threshold2" (string_of_int (Re1740.fast_gzip_threshold mod 1740));
  p1740 "enc headers gzip" (let (hs, body) = Re1740.headers ~encoding:Re1740.Gzip "hi1740" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1740 "enc compress small" (match Re1740.compress "x1740" (Some Re1740.Zstd) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1740 "enc compress none enc" (match Re1740.compress "" (Some Re1740.None_encoding) with Some _ -> "some" | None -> "none");
  p1740 "enc decompress plain" (match Re1740.decompress Re1740.Zstd "not-zstd1740" with Some s -> s | None -> "none");
  (* route *)
  let module R1740 = A1740.Route_adapter in
  let proto : (Json.t, string, int) R1740.protocol = { id="p3480";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1740.http ~name:"n1740" ~kind:"k1740" ~protocol:proto ~path:"/v1740/" in
  let model = { R1740.id="m1740"; provider="prov1740"; api } in
  let reqh = R1740.request ~model:{model with api=R1740.with_base_url api "http://h"} ~prompt:"yo1740" in
  p1740 "route compile slash" (match R1740.compile reqh with Ok pr -> pr.url ^ " " ^ js1740 pr.body | Error e -> e.message);
  p1740 "route terminal ok" (match R1740.require_terminal ~route:"r1740"
      [Turn.Text_delta{id="1";text="only1740";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1740 "route terminal no finish" (match R1740.require_terminal ~route:"r1740"
      [Turn.Text_delta{id="1";text="hi1740";native=None}; Turn.Text_delta{id="2";text="more1740";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1740 "route stream empty" (match R1740.stream ~send:(fun ~url:_ ~body:_ -> "finish") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1740 "route generate finish2" (match R1740.generate ~send:(fun ~url:_ ~body:_ -> "x1740\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1740 = List.rev !collected1740 in
   let slice1740 a1740 b1740 =
     List.filteri (fun i1740 _ -> i1740 >= a1740 && i1740 < b1740) all1740
   in
   check "D1740 1 token sub sum"
     (slice1740 0 8 =
      [
        "0.";
        "-nan";
        "nan";
        "0.";
        "1.171";
        "0.";
        "1740.";
        "0.5" ])
   ;
   check "D1740 2 visible tool-result"
     (slice1740 8 16 =
      [
        "3480.";
        "1740.";
        "0.";
        "0.";
        "{\"type\":\"json\",\"value\":[]}";
        "{\"type\":\"json\",\"value\":{\"a1740\":true}}";
        "{\"type\":\"content\",\"value\":\"x1740\"}";
        "{\"type\":\"Error\",\"value\":1740}" ])
   ;
   check "D1740 3 is-value sanitize"
     (slice1740 16 24 =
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
   check "D1740 4 sanitize json allow repair"
     (slice1740 24 32 =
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
   check "D1740 5 repair parse-partial"
     (slice1740 32 40 =
      [
        "7931373430090078";
        "7f08";
        "e29d84";
        "\"\239\191\189b1740\"";
        "{\"\239\191\189k1740\":3480}";
        "{\"a\":[{\"b1740\":[{\"c1740\":\"1740\239\191\189\"}]}]}";
        "12 0 496 1740 384 0 0 10";
        "{\\\"j\\\":[1740,],}" ])
   ;
   check "D1740 6 parse-partial shapes"
     (slice1740 40 48 =
      [
        "{'k':3480}";
        "\\\"\\\\ud800\\\\udc00\\\"";
        "\\\"\\\\u1740x\\\"";
        "\\\"a\\\\fb\\\"";
        "[null,true,]";
        "Malformed:invalid number at position 0";
        "[1740,3480]";
        "{\"a\":1740}" ])
   ;
   check "D1740 7 parse-partial allow merge"
     (slice1740 48 56 =
      [
        "\"x1740\"";
        "[]";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "[]";
        "Malformed:invalid number at position 0";
        "1740" ])
   ;
   check "D1740 8 merge cost-matches"
     (slice1740 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"s1740\"";
        "[1740,3480]";
        "{}";
        "[1740e-999]";
        "[1740]";
        "\"s1740\"";
        "1740" ])
   ;
   check "D1740 9 cost-matches ops"
     (slice1740 64 72 =
      [
        "true";
        "[1740]";
        "Infinity";
        "-Infinity";
        "1740";
        "[1740]";
        "{\"a\":3480}";
        "{\"a\":[3480]}" ])
   ;
   check "D1740 10 override factor"
     (slice1740 72 80 =
      [
        "{\"a\":1740,\"b\":3480,\"c\":5220}";
        "{\"a\":1740}";
        "{\"a\":{\"b\":{\"d\":3480},\"c\":3480}}";
        "{\"a\":3480,\"when\":{\"x\":1740}}";
        "{\"a\":1740}";
        "true";
        "true";
        "None" ])
   ;
   check "D1740 11 factor estimate"
     (slice1740 80 88 =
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
   check "D1740 12 estimate facts trim encode"
     (slice1740 88 96 =
      [
        "false";
        "{\"price\":1740,\"overrides\":\"x1740\"}";
        "{\"price\":1740,\"overrides\":[1740]}";
        "{\"price\":5220,\"overrides\":[{\"price\":3480},{\"when\":{},\"price\":5220}],\"when\":{}}";
        "{\"price\":3480,\"overrides\":[{\"when\":{\"x\":{\"equals\":1740}},\"price\":3480},{\"price\":5220}],\"when\":{\"x\":{\"equals\":1740}}}";
        "1.";
        "3480.";
        "1." ])
   ;
   check "D1740 13 encode valid-url"
     (slice1740 96 104 =
      [
        "1.";
        "1740.";
        "1.";
        "1740.";
        "0.";
        "3480.";
        "0.";
        "1740." ])
   ;
   check "D1740 14 valid-url query endpoint"
     (slice1740 104 112 =
      [
        "0.";
        "3480.";
        "nan";
        "serviceTier=priority1740,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1740h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=3480.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1740/api";
        "" ])
   ;
   check "D1740 15 endpoint normalize"
     (slice1740 112 120 =
      [
        "a%2Fb%3Fc%23d";
        "~1740._-";
        "x%20y%25z1740";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1740 16 normalize fold"
     (slice1740 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p?x=1740#frag&z=";
        "http://h/p?b=v1740";
        "http://h/p?a=1740&b=3480";
        "http://h/p?a=1740&a=3480";
        "http://h/api/v1740" ])
   ;
   check "D1740 17 fold secret auth"
     (slice1740 128 136 =
      [
        "http://h/v1740/?a=1740&a=3480";
        "InvalidRequest: Invalid request URL: ";
        "user:[text:first1740] | assistant:[call:c1740/f1740] | tool:[res:c1740/f1740={\"type\":\"text\",\"value\":\"ok1740\"}]";
        "assistant:[call:1740/h1740] | tool:[res:1740/h1740={\"type\":\"text\",\"value\":\"ok1740\"}]";
        "assistant:[call:1740/f,call:3480/g] | tool:[res:1740/f={\"type\":\"text\",\"value\":\"a1740\"},res:3480/g={\"type\":\"text\",\"value\":\"dup1740\"}]";
        "developer:[text:dev1740]";
        "user:[file:{\"uri\":\"u1740.pdf\",\"mime\":\"application/pdf\"}]";
        "assistant:[call:1740/f] | tool:[res:1740/f={\"type\":\"text\",\"value\":\"x1740\"}]" ])
   ;
   check "D1740 18 auth headers api-key"
     (slice1740 136 144 =
      [
        "user:[text:mid1740] | tool:[res:1740/f={\"type\":\"text\",\"value\":\"x1740\"}]";
        "T:a1740b1740,R:r1740";
        "none";
        "Some:part1740";
        "t1740a,t1740a";
        "T:ghost1740";
        "T:fin1740b1740";
        "R:r1740" ])
   ;
   check "D1740 19 auth custom media kind"
     (slice1740 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1740";
        "X-A=1740,x-a=3480,x-c=5220";
        "X-B=3480";
        "Ok authorization=Bearer  ";
        "Ok =v1740";
        "Ok authorization=Bearer v1740";
        "Ok " ])
   ;
   check "D1740 20 media detect extension"
     (slice1740 152 160 =
      [
        "Ok authorization=Bearer env1740";
        "Err :Missing auth credential: ";
        "Ok a=1740,b=3480";
        "Ok b=1740";
        "Authentication:Missing auth credential: ";
        "Err K1740:K1740 is not set";
        "image,audio,video,document,document,image";
        "image/gif" ])
   ;
   check "D1740 21 media data-url base64"
     (slice1740 160 168 =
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
   check "D1740 22 base64 make inline"
     (slice1740 168 176 =
      [
        "none";
        "image/jpeg";
        "image/png";
        "image/jpeg|b64:/9j/1740";
        "audio/mpeg|b64:SUQz";
        "image/png|b64:QQ";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/png|b64:QQ==" ])
   ;
   check "D1740 23 inline source asset"
     (slice1740 176 184 =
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
   check "D1740 24 asset gateway resolve"
     (slice1740 184 192 =
      [
        "41";
        "eA==,eHk=,eHl6,//4=,MTc0MA==";
        "application/octet-stream|url:https://h/x1740.png";
        "Invalid:Media data needs a mediaType because its type cannot be detected";
        "application/octet-stream|url:https://h/x1740.gif";
        "image/jpeg|/9g=|data:image/jpeg;base64,/9g=";
        "none";
        "true,true,false,false" ])
   ;
   check "D1740 25 resolve select cache"
     (slice1740 192 200 =
      [
        "{\"type\":\"bytes\",\"data\":\"\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/y1740.png\"}";
        "{\"type\":\"ref\",\"provider\":\"google\",\"id\":\"f1740\"}";
        "{\"source\":{\"type\":\"url\",\"url\":\"https://h/a1740.png\",\"mediaType\":\"image/png\"}}";
        "none";
        "None";
        "image/png|url:https://h/t1740.png";
        "all" ])
   ;
   check "D1740 26 cache manual breakpoints"
     (slice1740 200 208 =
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
   check "D1740 27 breakpoints places partial"
     (slice1740 208 216 =
      [
        "true false none";
        "tools[ns1740(1),b1740*] sys[text*] msgs[assistant:text,user:image*]";
        "tools[t1740*] sys[text] msgs[user:text*+text]";
        "tools[] sys[] msgs[]";
        "1 0 4";
        "{\"type\":\"ephemeral\"}";
        "none/none";
        "true" ])
   ;
   check "D1740 28 partial extraction"
     (slice1740 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"hi1740\"}";
        "";
        "none";
        "new1740";
        "old1740";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1740 29 extraction decode response"
     (slice1740 224 232 =
      [
        "/a/b/c1740|//";
        "{\"model\":\"m1740\",\"state\":\"input1740\",\"fields\":{\"h1740\":{\"type\":\"text\"},\"i1740\":{\"type\":\"list\"}}}";
        "ok";
        "true,true,true,true";
        "{\"value\":\"x1740\"}";
        "{\"value\":1740.5}";
        "{\"value\":\"2027-01-01\"}";
        "{\"value\":[1740]}" ])
   ;
   check "D1740 30 compaction encoding"
     (slice1740 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1740\"} usage=None/None/None";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1740/i1740";
        "none";
        "none" ])
   ;
   check "D1740 31 encoding route"
     (slice1740 240 248 =
      [
        "1/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: trigger1740";
        "Unknown compaction mechanism: auto1740";
        "gzip,zstd,none,none";
        "452";
        "content-type=application/json,content-encoding=gzip|26" ])
   ;
   check "D1740 32 route terminal stream"
     (slice1740 248 256 =
      [
        "18";
        "none";
        "none";
        "http://h/v1740/ {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "ok 1";
        "ok parts=1" ]))
  ;
  (* D1741 Provider_openai four-hundred-tenth
     deep boundary remainder: rotation D1738
     Provider_openai four-hundred-ninth/D1739
     Provider_gemini four-hundred-ninth/D1740
     Ai_core four-hundred-tenth, this
     Provider_openai four-hundred-tenth, next
     D1742 Provider_gemini four-hundred-tenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1738-D1740 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004 lines with
     four hundred and nine prior faces still has
     a full remainder (159/256 values differ
     from D1738 after rotation normalization,
     generic-numeric 137/256), so no fallback.
     Pins flipped spellings/shapes vs D1738 with
     1741/3482 values (gen1741 flips 255/255
     gen576 pairs forward a->b, same base
     direction as D1735, opposite D1738;
     no exception, tier missing measured
     forward-noexc 0,
     forward+single best 0 pair113,
     reverse-noexc 238,
     reverse+single best 237 pair0, unique
     no-exception zero tier forward,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new invalid escape,
     escapes only quote/backslash/n/r/t,
     see gen1741.py):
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
     (per-label detail in body1741.inc /
     labels1741.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module P1741 = Provider_openai in
  let js1741 = P1741.json_to_string in
  let obj1741 f1741 = Message.Object f1741 in
  let str1741 s1741 = Message.String s1741 in
  let so1741 = function None -> "None" | Some s1741 -> "Some " ^ s1741 in
  let fo1741 = function
    | None -> "None" | Some f1741 -> "Some " ^ string_of_float f1741 in
  let io1741 = function
    | None -> "None" | Some i1741 -> "Some " ^ string_of_int i1741 in
  let b1741 = string_of_bool in
  let req1741 ?(provider1741 = "openai") ?(base_url1741 = "")
      ?(model1741 = "m1741") msgs1741 =
    { (P1741.default_request ~provider:provider1741 ~model:model1741 msgs1741)
      with P1741.base_url = base_url1741 } in
  let err1741 (e1741 : P1741.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1741.problem e1741.message (io1741 e1741.status) (so1741 e1741.code)
      (so1741 e1741.body)
      (match e1741.http with
       | None -> "None"
       | Some h1741 ->
           h1741.Provider_error.url ^ "/" ^ string_of_int h1741.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1741, v1741) -> k1741 ^ "=" ^ v1741) h1741.headers))
      (io1741 e1741.retry_after_ms) (so1741 e1741.cause) in
  let usage1741 = function
    | None -> "None"
    | Some (u1741 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1741 u1741.inputTokens) (fo1741 u1741.outputTokens)
          (fo1741 u1741.nonCachedInputTokens) (fo1741 u1741.cacheReadInputTokens)
          (fo1741 u1741.cacheWriteInputTokens) (fo1741 u1741.reasoningTokens)
          (fo1741 u1741.totalTokens) (fo1741 u1741.cost_usd)
          (match u1741.cost_source with None -> "-" | Some s1741 -> s1741) in
  let ev1741 = function
    | Turn.Text_start t1741 -> "Text_start " ^ t1741.id
    | Turn.Text_delta t1741 -> "Text_delta " ^ t1741.id ^ " " ^ t1741.text
    | Turn.Text_end t1741 -> "Text_end " ^ t1741.id
    | Turn.Reasoning_start t1741 -> "Reasoning_start " ^ t1741.id
    | Turn.Reasoning_delta t1741 ->
        "Reasoning_delta " ^ t1741.id ^ " " ^ t1741.text
    | Turn.Reasoning_end t1741 -> "Reasoning_end " ^ t1741.id
    | Turn.Tool_input_start t1741 -> "Tool_input_start " ^ t1741.id ^ " " ^ t1741.name
    | Turn.Tool_input_delta t1741 ->
        "Tool_input_delta " ^ t1741.id ^ " " ^ t1741.name ^ " " ^ t1741.text
    | Turn.Tool_input_end t1741 -> "Tool_input_end " ^ t1741.id ^ " " ^ t1741.name
    | Turn.Tool_input_error t1741 ->
        "Tool_input_error " ^ t1741.id ^ " " ^ t1741.name ^ " raw=" ^ t1741.raw
    | Turn.Tool_call t1741 ->
        "Tool_call " ^ t1741.id ^ " " ^ t1741.name ^ " " ^ js1741 t1741.input
        ^ " pe=" ^ (match t1741.providerExecuted with
                    | None -> "-" | Some x1741 -> b1741 x1741)
        ^ " nat=" ^ (match t1741.native with
                     | None -> "-" | Some ns1741 -> js1741 (obj1741 ns1741))
    | Turn.Finish t1741 ->
        "Finish " ^ Turn.finish_reason_to_string t1741.finish.Turn.reason
        ^ " raw=" ^ Option.value t1741.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1741 t1741.usage
    | Turn.Raw r1741 -> "Raw " ^ js1741 r1741
    | _ -> "Other" in
  let evs1741 = function
    | Ok es1741 ->
        "Ok[" ^ string_of_int (List.length es1741) ^ "] "
        ^ String.concat " | " (List.map ev1741 es1741)
    | Error e1741 -> "Error " ^ err1741 e1741 in
  let seq1741 ?(require1741 = true) ?(raw1741 = false) payloads1741 =
    let parser1741 =
      P1741.create_parser ~require_finish_reason:require1741
        ~include_raw:raw1741 () in
    let steps1741 =
      List.map (fun p1741 -> evs1741 (P1741.step parser1741 p1741)) payloads1741 in
    String.concat " ;; " steps1741
    ^ " ;; finish: " ^ evs1741 (P1741.finish_events parser1741) in
  let sse1741 ?(require1741 = true) ?(raw1741 = false) body1741 =
    evs1741
      (P1741.parse_sse ~require_finish_reason:require1741 ~include_raw:raw1741
         body1741) in
  let expl1741 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1741 ->
        "targets[" ^ String.concat "," t1741.targets ^ "]cap="
        ^ io1741 t1741.max_breakpoints in
  let asset1741 source1741 mt1741 : Ai_core.Media.asset =
    { source = source1741; media_type = mt1741 } in
  let bytes1741 mt1741 data1741 =
    asset1741 (Ai_core.Media.Bytes { data = data1741; media_type = mt1741 }) mt1741 in
  let b64_1741 mt1741 data1741 =
    asset1741 (Ai_core.Media.Base64 { data = data1741; media_type = mt1741 }) mt1741 in
  let url1741 mt1741 u1741 =
    asset1741
      (Ai_core.Media.Url { url = u1741; media_type = Some mt1741; expires_at = None })
      mt1741 in
  let ref1741 mt1741 =
    asset1741
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1741 })
      mt1741 in
  let try1741 f1741 = try js1741 (f1741 ()) with Failure m1741 -> "Failure:" ^ m1741 in
  let text1741 t1741 = Ai_core.Content_part.Text t1741 in
  let med1741 ?filename1741 a1741 =
    Ai_core.Content_part.Media { asset = a1741; filename = filename1741; native = None } in
  let marker1741 = Some (obj1741 [ ("type", str1741 "ephemeral") ]) in
  let asst1741 ?(text1741 = "") ?reasoning1741 ?(parts1741 = []) ?(calls1741 = []) () =
    P1741.Assistant
      { text = text1741; reasoning = reasoning1741; reasoning_parts = parts1741;
        tool_calls = calls1741 } in
  let call1741 id1741 name1741 input1741 : P1741.tool_call =
    { id = id1741; name = name1741; input = input1741; native = None } in
  let tool1741 name1741 =
    P1741.make_tool ~name:name1741 ~description:"d" ~input_schema:(obj1741 []) () in
  let body1741 r1741 = try1741 (fun () -> P1741.body r1741) in
  let schema1741 =
    obj1741
      [ ("type", str1741 "object");
        ("properties", obj1741 [ ("input", obj1741 [ ("type", str1741 "string") ]) ]);
        ("required", Message.Array [ str1741 "input" ]) ] in
  let ff1741 name1741 =
    P1741.make_tool ~name:name1741 ~description:"d" ~input_schema:schema1741
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1741 r1741 = expl1741 (P1741.explicit_of_request r1741) in
  let fr1741 r1741 =
    match P1741.map_finish_reason r1741 with
    | Ok f1741 -> Turn.finish_reason_to_string f1741
    | Error e1741 -> "Error:" ^ e1741.problem ^ ":" ^ e1741.message in
   let collected1741 = ref [] in
   let p1741 _label1741 value1741 = collected1741 := value1741 :: !collected1741 in
  (
  p1741 "consts rev" (P1741.path ^ "|" ^ P1741.default_base_url ^ "|" ^ P1741.adapter);
  p1741 "body empty model slash" (body1741 (req1741 ~model1741:"1741@Model:1741;z=3482" []));
  p1741 "js float 0" (js1741 (Message.Float (1741.375)));
  p1741 "js float 1" (js1741 (Message.Float (-1.741)));
  p1741 "js float 2" (js1741 (Message.Float (17.41e11)));
  p1741 "js float 3" (js1741 (Message.Float (-3.482e14)));
  p1741 "js float 4" (js1741 (Message.Float (1741.3482)));
  p1741 "js float 5" (js1741 (Message.Float (2e-323)));
  p1741 "js float 6" (js1741 (Message.Float (17.41e-308)));
  p1741 "js float 7" (js1741 (Message.Float (2.2250738585072014e-308)));
  p1741 "mj '00'" (js1741 (P1741.message_of_json (Json.Number "174100")));
  p1741 "mj '-00'" (js1741 (P1741.message_of_json (Json.Number "+1741.5")));
  p1741 "mj '+2'" (js1741 (P1741.message_of_json (Json.Number "1741E3")));
  p1741 "mj '007'" (js1741 (P1741.message_of_json (Json.Number "1741_000_1741")));
  p1741 "mj '2.'" (js1741 (P1741.message_of_json (Json.Number "1741.e2")));
  p1741 "mj '.25'" (js1741 (P1741.message_of_json (Json.Number "-.1741")));
  p1741 "mj '2e'" (js1741 (P1741.message_of_json (Json.Number "1741e")));
  p1741 "mj '2e-'" (js1741 (P1741.message_of_json (Json.Number "1741e+")));
  p1741 "mj '0x1f'" (js1741 (P1741.message_of_json (Json.Number "0b101")));
  p1741 "mj '2_000'" (js1741 (P1741.message_of_json (Json.Number "1741_")));
  p1741 "jom 0.2" (Json.to_string (P1741.json_of_message (Message.Float (0.))));
  p1741 "jom 2e6" (Json.to_string (P1741.json_of_message (Message.Float (-17.41e5))));
  p1741 "jom 2e7" (Json.to_string (P1741.json_of_message (Message.Float (17.41e-7))));
  p1741 "jom -2e-7" (Json.to_string (P1741.json_of_message (Message.Float (2.718281828459045))));
  p1741 "jom 5.49174113482174123" (Json.to_string (P1741.json_of_message (Message.Float (nan))));
  p1741 "jom nan" (Json.to_string (P1741.json_of_message (Message.Float (neg_infinity))));
  p1741 "jom infinity" (Json.to_string (P1741.json_of_message (Message.Float (1741.1741))));
  p1741 "jom neg_infinity" (Json.to_string (P1741.json_of_message (Message.Float (-174117411741174117411741.))));
  p1741 "field shape" (js1741 (obj1741 (P1741.opt_field "aa1741" (Some Message.Null) [("bb1741", Message.Int 1741)])));
  p1741 "field shape" (io1741 (P1741.int_field "nn1741" (obj1741 [("nn1741", Message.Bool false)])));
  p1741 "native header" ((match P1741.native_header (Some [("a", obj1741 [("header", Message.Array [])])]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "native header" ((match P1741.native_header (Some [("a", str1741 "header")]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "native header" ((match P1741.native_header (Some [("a", obj1741 [("header", Message.Int 3482)]); ("b", obj1741 [("header", Message.Array [str1741 "h1741"])])]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "native header" ((match P1741.native_header (Some [("a", obj1741 [("Header", str1741 "cap1741")])]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "native header" ((match P1741.native_header (Some [("a", obj1741 [("header", obj1741 [("z1741", str1741 "nested1741")])])]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "native header" ((match P1741.native_header (Some [("k1741", obj1741 [("header", obj1741 [])])]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "native header" ((match P1741.native_header (Some [("a", obj1741 [("header", Message.Null); ("header", str1741 "second1741")])]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "native header" ((match P1741.native_header (Some [("header", obj1741 [("header", str1741 "deep1741")])]) with None -> "None" | Some j1741 -> Json.to_string j1741));
  p1741 "audio audio/aac1741" (P1741.audio_format "audio/opus1741");
  p1741 "audio audio/x-aac1741" (P1741.audio_format "audio/x-opus1741");
  p1741 "audio audio/xx-aac1741" (P1741.audio_format "audio/vnd.opus1741");
  p1741 "audio audio/X-AAC1741" (P1741.audio_format "Audio/Opus1741");
  p1741 "audio aac" (P1741.audio_format "opus");
  p1741 "audio x-flac" (P1741.audio_format "x-opus");
  p1741 "audio audio/vnd.wave;codecs=1741" (P1741.audio_format "audio/ogg; codecs=1741");
  p1741 "audio audio/" (P1741.audio_format "audio1741");
  p1741 "audio /" (P1741.audio_format "1741/");
  p1741 "audio " (P1741.audio_format " ");
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (bytes1741 "image/jxl1741" "zz1741") None));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (b64_1741 "image/bmp1741" "Qk0=") (Some "x1741.bmp")));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (url1741 "video/webm1741" "http://v1741") None));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (bytes1741 "video/mov1741" "zz1741") None));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (ref1741 "audio/mpeg1741") None));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (ref1741 "image/gif1741") (Some "n1741.gif")));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (bytes1741 "text/csv1741" "a,1741") None));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (url1741 "audio/mpeg" "http://j1741") None));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (bytes1741 "audio/aac1741" "zz1741") (Some "a1741.aac")));
  p1741 "media" (try1741 (fun () -> P1741.lower_media_part (b64_1741 "audio/opus1741" "T2dn") None));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content None [text1741 "a1741"; text1741 "b1741"]));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content marker1741 [text1741 "m1741"; med1741 (bytes1741 "image/png" "zz")]));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content None [med1741 (url1741 "image/png" "http://i"); med1741 (url1741 "image/jpeg" "http://j")]));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content marker1741 []));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content None [text1741 ""]));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content None [med1741 (url1741 "image/png" "http://i"); text1741 "after1741"]));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content marker1741 [text1741 "x1741"]));
  p1741 "luc" (try1741 (fun () -> P1741.lower_user_content (Some (obj1741 [("type", str1741 "ephemeral"); ("ttl", str1741 "1741")])) [text1741 "b1741"]));
  p1741 "wrap lower" (P1741.wrap_system_update "&1741;");
  p1741 "wrap lower" (P1741.wrap_system_update "\"1741\" & 'x'");
  p1741 "wrap lower" (P1741.wrap_system_update "&quot;1741&quot;");
  p1741 "wrap lower" (try1741 (fun () -> P1741.lower_message (P1741.System "\r1741")));
  p1741 "wrap lower" (try1741 (fun () -> P1741.lower_message (P1741.User "\t u1741 \n")));
  p1741 "wrap lower" (try1741 (fun () -> P1741.lower_message (P1741.System_update "  ")));
  p1741 "wrap lower" (try1741 (fun () -> P1741.lower_message ~groq:true (P1741.System_update "x1741")));
  p1741 "wrap lower" (try1741 (fun () -> P1741.lower_message (P1741.User_content [])));
  p1741 "wrap lower" (try1741 (fun () -> P1741.lower_message (P1741.User_content [text1741 "h1741"; text1741 "i1741"])));
  p1741 "wrap lower" (try1741 (fun () -> P1741.lower_message ~custom:(P1741.custom_tools [ff1741 "f1741"] ["grammar1741"]) (P1741.User "u1741")));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message (asst1741 ~text1741:"a1741" ~reasoning1741:"r1741" ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message (asst1741 ~reasoning1741:"" ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message ~groq:true (asst1741 ~reasoning1741:"r1741" ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message (asst1741 ~calls1741:[call1741 "1741" "f1741" (Message.Array [Message.Int 1741])] ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message (asst1741 ~text1741:"t" ~calls1741:[call1741 "1" "f" (obj1741 [("n1741", str1741 "v1741")])] ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message (asst1741 ~calls1741:[call1741 "1" "f" (Message.Float 17.41); call1741 "22" "g" (Message.Bool false)] ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message ~custom:(P1741.custom_tools [ff1741 "f1741"] ["text"]) (asst1741 ~calls1741:[call1741 "1" "f" (obj1741 [("input", str1741 "hi1741")])] ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message ~custom:(P1741.custom_tools [ff1741 "f1741"] ["text"]) (asst1741 ~calls1741:[call1741 "1" "f" (obj1741 [("input", Message.Null)])] ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message ~custom:(P1741.custom_tools [ff1741 "f1741"] ["text"]) (asst1741 ~calls1741:[call1741 "1" "g" (obj1741 [("input", obj1741 [])])] ())));
  p1741 "assistant" (try1741 (fun () -> P1741.lower_message (asst1741 ~parts1741:[("p1741", None); ("q1741", Some [("openai", obj1741 [("k1741", str1741 "v1741")])])] ~text1741:"t1741" ())));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Tool_result {id="x1741"; content="r1741"})));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Tool_result {id=" "; content=" "})));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Tool_result_content {id="1"; content=[med1741 (url1741 "image/png" "http://i"); text1741 "cap1741 tail"]})));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Tool_result_content {id="1"; content=[text1741 "only1741"]})));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Assistant_content [])));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Assistant_content [text1741 "a1741"; med1741 (url1741 "image/png" "http://i")])));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Assistant_compaction {provider="r1741"; id=None; encrypted=Some "e1741"; text=None})));
  p1741 "toolcontent" (try1741 (fun () -> P1741.lower_message (P1741.Effort_update (Some "low1741"))));
  p1741 "cached" (try1741 (fun () -> P1741.lower_message_cached marker1741 (P1741.System "s1741")));
  p1741 "cached" (try1741 (fun () -> P1741.lower_message_cached None (P1741.User_content [text1741 "c1741"])));
  p1741 "cached" (try1741 (fun () -> P1741.lower_message_cached marker1741 (P1741.User "u1741")));
  p1741 "cached" (try1741 (fun () -> P1741.lower_message_cached marker1741 (P1741.User_content [text1741 "a1741"; text1741 "b1741"])));
  p1741 "cached" (try1741 (fun () -> P1741.lower_message_cached marker1741 (asst1741 ~text1741:"t1741" ~reasoning1741:"r1741" ())));
  p1741 "cached" (try1741 (fun () -> P1741.lower_message_cached marker1741 (P1741.Tool_result {id="1"; content="r1741"})));
  p1741 "cached" (js1741 (Message.Array (P1741.lower_messages_cached marker1741 (P1741.User "u1741"))));
  p1741 "cached" (js1741 (Message.Array (P1741.lower_messages_cached None (P1741.Tool_result_content {id="1"; content=[text1741 "a1741"; text1741 "b1741"]}))));
  p1741 "cached" (js1741 (Message.Array (P1741.lower_messages_cached None (P1741.User_content [med1741 (url1741 "image/png" "http://i")]))));
  p1741 "cached" (try1741 (fun () -> P1741.lower_message_cached marker1741 (P1741.System_update "x1741")));
  p1741 "has tool" (b1741 (P1741.has_tool_history [P1741.Tool_result {id="1"; content="r1741"}]));
  p1741 "has tool" (b1741 (P1741.has_tool_history [asst1741 ~calls1741:[call1741 "1" "f1741" (obj1741 [])] ()]));
  p1741 "has tool" (b1741 (P1741.has_tool_history [P1741.System_update "x1741"]));
  p1741 "has tool" (b1741 (P1741.has_tool_history [P1741.Assistant_content [med1741 (url1741 "image/png" "http://i")]]));
  p1741 "has tool" (b1741 (P1741.has_tool_history [asst1741 ~parts1741:[("p1741", None)] ()]));
  p1741 "has tool" (b1741 (P1741.has_tool_history [P1741.User "u1741"; P1741.Tool_result_content {id="1"; content=[text1741 "r1741"]}]));
  p1741 "contains" (b1741 (P1741.contains_sub "17415" "55"));
  p1741 "contains" (b1741 (P1741.contains_sub "abc" "c1741"));
  p1741 "contains" (b1741 (P1741.contains_sub "" "1741"));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"groq1741" ~base_url1741:"" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"groq1741" ~base_url1741:"" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"groq1741" ~base_url1741:"" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"openrouter1741" ~base_url1741:"" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"openrouter1741" ~base_url1741:"" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"openrouter1741" ~base_url1741:"" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"together1741" ~base_url1741:"" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"together1741" ~base_url1741:"" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"together1741" ~base_url1741:"" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"fireworks1741" ~base_url1741:"" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"fireworks1741" ~base_url1741:"" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"fireworks1741" ~base_url1741:"" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"cerebras1741" ~base_url1741:"" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"cerebras1741" ~base_url1741:"" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"cerebras1741" ~base_url1741:"" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"xai1741" ~base_url1741:"" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"xai1741" ~base_url1741:"" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"xai1741" ~base_url1741:"" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"perplexity1741" ~base_url1741:"" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"perplexity1741" ~base_url1741:"" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"perplexity1741" ~base_url1741:"" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"x" ~base_url1741:"https://api.z.ai/api/paas/v4" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"x" ~base_url1741:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"x" ~base_url1741:"https://api.deepseek.com/v1" [])));
  p1741 "detect" (P1741.max_tokens_field (req1741 ~provider1741:"x" ~base_url1741:"https://api.moonshot.cn/v1" []) ^ "/" ^ b1741 (P1741.supports_store (req1741 ~provider1741:"x" ~base_url1741:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1741 (P1741.supports_strict_mode (req1741 ~provider1741:"x" ~base_url1741:"https://api.z.ai/api/paas/v4" [])));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"openai" ~base_url1741:"" ~model1741:"gpt-1741" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"digitalocean" ~base_url1741:"" ~model1741:"m1741" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"openrouter" ~base_url1741:"" ~model1741:"anthropic/claude-1741" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"openrouter" ~base_url1741:"" ~model1741:"openai/gpt-1741-mini" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"alibaba" ~base_url1741:"" ~model1741:"qwen3-1741-max" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"alibaba" ~base_url1741:"" ~model1741:"qwq-1741" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"alibaba" ~base_url1741:"" ~model1741:"glm-1741" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"x" ~base_url1741:"https://openrouter.ai/api/v1" ~model1741:"google/gemini-1741" []));
  p1741 "explicit" (show_expl1741 (req1741 ~provider1741:"x" ~base_url1741:"https://inference.do-ai.run/v1" ~model1741:"claude1741" []));
  p1741 "split" ((let (s1741,o1741,r1741)=P1741.split_system [P1741.System "a1741"] in String.concat "+" s1741 ^ "@" ^ string_of_int o1741 ^ "/" ^ string_of_int (List.length r1741)));
  p1741 "split" ((let (s1741,o1741,r1741)=P1741.split_system [P1741.System_update "x1741"; P1741.System "a1741"; P1741.User "u"] in String.concat "+" s1741 ^ "@" ^ string_of_int o1741 ^ "/" ^ string_of_int (List.length r1741)));
  p1741 "split" ((let (s1741,o1741,r1741)=P1741.split_system [P1741.User "u"; P1741.System_update "x1741"] in String.concat "+" s1741 ^ "@" ^ string_of_int o1741 ^ "/" ^ string_of_int (List.length r1741)));
  p1741 "split" ((let (s1741,o1741,r1741)=P1741.split_system [P1741.System ""; P1741.User "u"; P1741.System "d1741"] in String.concat "+" s1741 ^ "@" ^ string_of_int o1741 ^ "/" ^ string_of_int (List.length r1741)));
  p1741 "abstract" ((let a1741=P1741.abstract_message (P1741.System "s1741") in a1741.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1741 -> pt1741.Ai_core.Cache_policy.kind) a1741.content)));
  p1741 "abstract" ((let a1741=P1741.abstract_message (P1741.User "u1741") in a1741.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1741 -> pt1741.Ai_core.Cache_policy.kind) a1741.content)));
  p1741 "abstract" ((let a1741=P1741.abstract_message (P1741.Tool_result {id="1"; content="r1741"}) in a1741.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1741 -> pt1741.Ai_core.Cache_policy.kind) a1741.content)));
  p1741 "abstract" ((let a1741=P1741.abstract_message (P1741.Assistant_content [text1741 "a1741"]) in a1741.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1741 -> pt1741.Ai_core.Cache_policy.kind) a1741.content)));
  p1741 "abstract" ((let a1741=P1741.abstract_message (P1741.Effort_update None) in a1741.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1741 -> pt1741.Ai_core.Cache_policy.kind) a1741.content)));
  p1741 "cache" ((let (mm1741,tm1741)=P1741.cache_markers (req1741 [P1741.User "u1741"]) in string_of_int (List.length mm1741) ^ "/" ^ string_of_int (List.length tm1741)));
  p1741 "cache" ((let (mm1741,tm1741)=P1741.cache_markers { (req1741 ~provider1741:"openrouter" [P1741.System "s"; P1741.User "u"]) with P1741.tools=[tool1741 "f1741"] } in String.concat "," (List.map (fun (i1741,m1741)->string_of_int i1741 ^ "=" ^ (match m1741 with None->"-"|Some v1741->js1741 v1741)) mm1741) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1741->js1741 v1741) tm1741)));
  p1741 "cache" ((let p1741=P1741.cache_placement { (req1741 ~provider1741:"digitalocean" [P1741.System "s"; P1741.User "u"]) with P1741.tools=[tool1741 "f1741"; tool1741 "g1741"] } in string_of_int (List.length p1741.system_hints) ^ "/" ^ string_of_int (List.length p1741.message_hints) ^ "/" ^ string_of_int (List.length p1741.tool_hints)));
  p1741 "cache" (body1741 { (req1741 ~provider1741:"openrouter" [P1741.System "s"; P1741.User "u"]) with P1741.tools=[tool1741 "f1741"] });
  p1741 "cache" (body1741 { (req1741 [P1741.System "s"; P1741.User "u"]) with P1741.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some true });
  p1741 "cache" (body1741 { (req1741 [P1741.System "s"; P1741.User "u"]) with P1741.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=None });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.max_tokens=Some 1741 });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.temperature=Some 1.741 });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.top_p=Some 1.741; frequency_penalty=Some 1.741; presence_penalty=Some (-1.741) });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.seed=Some 1741; stop=Some ["b1741"] });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.reasoning_effort=Some "low1741" });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.store=Some true });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.parallel_tool_calls=Some false });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.metadata=Some [("k1741","v1741")]; safety_identifier=Some "s1741"; prompt_cache_key=Some "k1741"; service_tier=Some "default1741"; verbosity=Some "low1741" });
  p1741 "body opts" (body1741 { (req1741 [P1741.User "u"]) with P1741.stream_usage=true });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[tool1741 "f1741"] });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[tool1741 "f1741"; tool1741 "g1741"]; tool_choice=Some P1741.Auto });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[tool1741 "f1741"; tool1741 "g1741"]; tool_choice=Some P1741.Required });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[tool1741 "f1741"]; tool_choice=Some P1741.None_choice });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[tool1741 "f1741"]; tool_choice=Some (P1741.Function "g1741") });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tool_choice=Some P1741.Auto });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tool_choice=Some P1741.None_choice });
  p1741 "body tools" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[P1741.make_tool ~name:"" ~description:"" ~input_schema:Message.Null ()] });
  p1741 "body tools" (body1741 { (req1741 ~provider1741:"groq" [P1741.User "u"]) with P1741.groq=true; tools=[tool1741 "f1741"] });
  p1741 "body msgs" (body1741 (req1741 [P1741.System "s1741"; P1741.User "u1741"; asst1741 ~text1741:"a1741" (); P1741.User "v1741"]));
  p1741 "body msgs" (body1741 (req1741 [P1741.User "u"; P1741.System_update "x1741"; P1741.User "v1741"]));
  p1741 "body msgs" (body1741 (req1741 [P1741.System "s1741"; P1741.System_update "x1741"; P1741.User "u"]));
  p1741 "body msgs" (body1741 (req1741 [P1741.System ""; P1741.System "s1741"; P1741.User "u"]));
  p1741 "body msgs" (body1741 { (req1741 [P1741.User "u"]) with P1741.groq=true; reasoning_format=Some "raw"; include_reasoning=Some false; user=Some "u1741" });
  p1741 "body msgs" (body1741 { (req1741 ~model1741:"gpt-oss-1741b" [P1741.User "u"]) with P1741.groq=true });
  p1741 "body msgs" (body1741 { (req1741 [asst1741 ~text1741:"t1741" ~reasoning1741:"r1741" ()]) with P1741.groq=true });
  p1741 "body msgs" (body1741 (req1741 [P1741.Tool_result {id="1"; content="r1741"}; P1741.User "u1741"]));
  p1741 "classify" (err1741 (P1741.classify ~message:"m1741" ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"" ~status:1741 ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"Rate limit exceeded1741" ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"insufficient quota1741" ~status:402 ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"m" ~status:1741 ~code:"invalid api key1741" ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"m" ~status:1741 ~code:"model not found1741" ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"m" ~status:1741 ~retry_after_ms:1741 ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"m" ~status:1741 ~headers:[("retry-after","1741")] ~url:"https://api.openai.com/v1741" ()));
  p1741 "classify" (err1741 (P1741.classify ~message:"Context length exceeded1741" ~status:1741 ()));
  p1741 "http ci" (err1741 (P1741.with_http (P1741.classify ~message:"m1741" ()) ~url:"https://c1741" ~status:1741 ~headers:[]));
  p1741 "http ci" (err1741 (P1741.with_http (P1741.classify ~message:"m1741b" ~status:1741 ()) ~url:"https://d1741" ~status:(-1741) ~headers:[("Z1741","w")]));
  p1741 "http ci" (b1741 (P1741.contains_ci "World1741" "ORL"));
  p1741 "http ci" (b1741 (P1741.contains_ci "World1741" "orld1741 "));
  p1741 "http ci" (b1741 (P1741.contains_ci "" "a"));
  p1741 "http ci" (b1741 (P1741.contains_ci "xyz1741" ""));
  p1741 "finish stop" (fr1741 "STOP");
  p1741 "finish length" (fr1741 "Length");
  p1741 "finish tool_calls" (fr1741 "tool-calls");
  p1741 "finish content_filter" (fr1741 "content-filter");
  p1741 "finish function_call" (fr1741 "function-call");
  p1741 "finish eos" (fr1741 "EOS");
  p1741 "finish end_turn" (fr1741 "end-turn");
  p1741 "finish max_tokens" (fr1741 "max-tokens");
  p1741 "finish refusal" (fr1741 "Refusal");
  p1741 "usage" (fo1741 (P1741.sum_tokens [Some 1741.; Some 17.41]));
  p1741 "usage" (fo1741 (P1741.sum_tokens [Some (-1741.); Some 1741.]));
  p1741 "usage" (usage1741 (P1741.map_usage None));
  p1741 "usage" (usage1741 (P1741.map_usage (Some (obj1741 []))));
  p1741 "usage" (usage1741 (P1741.map_usage (Some (obj1741 [("prompt_tokens",Message.Int 1741);("completion_tokens",Message.Int 1741);("total_tokens",Message.Int 3482)]))));
  p1741 "usage" (usage1741 (P1741.map_usage (Some (obj1741 [("prompt_tokens",Message.Int 1741);("prompt_tokens_details",obj1741 [("cached_tokens",Message.Int 1741)])]))));
  p1741 "usage" (usage1741 (P1741.map_usage (Some (obj1741 [("completion_tokens",Message.Int 1741);("completion_tokens_details",obj1741 [("reasoning_tokens",Message.Int 1741)])]))));
  p1741 "usage" (usage1741 (P1741.map_usage (Some (obj1741 [("prompt_tokens",Message.Float 1741.9);("completion_tokens",str1741 "1741")]))));
  p1741 "usage" (usage1741 (P1741.map_usage (Some (obj1741 [("cost",Message.Float 1.741)]))));
  p1741 "reasoning" ((match P1741.reasoning_delta (obj1741 [("reasoning_content",str1741 "r1741")]) with None->"None"|Some (k1741,t1741)->k1741^"="^t1741));
  p1741 "reasoning" ((match P1741.reasoning_delta (obj1741 [("reasoning",str1741 "r1741")]) with None->"None"|Some (k1741,t1741)->k1741^"="^t1741));
  p1741 "reasoning" ((match P1741.reasoning_delta (obj1741 [("reasoning_text",str1741 "r1741b");("reasoning",str1741 "r1741")]) with None->"None"|Some (k1741,t1741)->k1741^"="^t1741));
  p1741 "reasoning" ((match P1741.reasoning_delta (obj1741 []) with None->"None"|Some (k1741,t1741)->k1741^"="^t1741));
  p1741 "reasoning" (so1741 (P1741.reasoning_detail_text (obj1741 [("reasoning_details",Message.Array [obj1741 [("type",str1741 "reasoning.text");("text",str1741 "T1741")]])]) ~hide_summary:false));
  p1741 "reasoning" (so1741 (P1741.reasoning_detail_text (obj1741 [("reasoning_details",Message.Array [obj1741 [("type",str1741 "summary");("summary",str1741 "S1741")]])]) ~hide_summary:true));
  p1741 "reasoning" (so1741 (P1741.reasoning_detail_text (obj1741 [("reasoning_details",str1741 "x1741")]) ~hide_summary:false));
  p1741 "reasoning" (so1741 (P1741.reasoning_detail_text (obj1741 [("reasoning_details",Message.Array [obj1741 [("type",str1741 "other1741")]])]) ~hide_summary:false));
  p1741 "step" (seq1741 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"e1741\",\"function\":{\"name\":\"g1741\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1741 "step" (seq1741 ["{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1741 "step" (seq1741 ["{\"choices\":[{\"delta\":{\"refusal\":\"no1741\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1741 "step" (seq1741 ["{\"error\":{\"message\":\"boom1741\",\"code\":\"c1741\"}}"]);
  p1741 "step" (seq1741 ["garbage1741"; "{\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1741 "step" (seq1741 ["{\"choices\":[{\"delta\":{\"content\":1741},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1741 "step" (seq1741 ["{\"choices\":null}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1741 "step" (seq1741 ["{\"choices\":[{\"delta\":null,\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1741 "step" (seq1741 ["{\"choices\":[{\"delta\":{\"content\":\"a1741\",\"reasoning_content\":\"r1741\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1741 "step usage" (seq1741 ["{\"usage\":{\"prompt_tokens\":1741,\"prompt_tokens_details\":{\"cached_tokens\":1741}}}"; "[DONE]"]);
  p1741 "step usage" (seq1741 ["{\"choices\":[{\"delta\":{\"content\":\"a1741\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":3482}}"; "[DONE]"]);
  p1741 "step usage" (seq1741 ~raw1741:true ["{\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1741 "step usage" (seq1741 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1741\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1741 "step usage" (seq1741 ["{\"choices\":[{\"delta\":{\"content\":\"x1741\"},\"finish_reason\":\"eos1741\"}]}"; "[DONE]"]);
  p1741 "step usage" (seq1741 ["{\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":17.41}}"; "[DONE]"]);
  p1741 "step tools" (seq1741 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"d1741\",\"function\":{\"name\":\"g1741\",\"arguments\":\"{\\\"y\\\":1741}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1741 "step tools" (seq1741 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1741\",\"function\":{\"name\":\"f1741\",\"arguments\":\"{\\\"x1741\\\":\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1741\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1741 "step tools" (seq1741 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1741\",\"function\":{\"name\":\"f1741\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1741\",\"function\":{\"name\":\"f1741\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1741 "step tools" (seq1741 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1741\",\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1741 "step tools" (seq1741 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":1741,\"function\":{\"name\":\"f1741\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1741 "step tools" (seq1741 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1741\",\"function\":{\"name\":\"f1741\",\"arguments\":\"not json1741\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1741 "sse" (sse1741 "id: 1741\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1741 "sse" (sse1741 "retry: 1741\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1741\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1741 "sse" (sse1741 "data: [DONE] \n\n");
  p1741 "sse" (sse1741 "");
  p1741 "sse" (sse1741 ~require1741:false "data: {\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"length\"}]}\n\n");
  p1741 "sse" (sse1741 "event: error1741\ndata: {\"error\":{\"message\":\"boom1741\"}}\n\n");
  p1741 "sse" (sse1741 "data: {\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]");
  p1741 "sse" (sse1741 "data: {\"choices\":[{\"delta\":{\"content\":\"a1741\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1741 "custom" (String.concat "," (List.map fst (P1741.custom_tools [ff1741 "f1741"] ["text"; "grammar1741"])));
  p1741 "custom" (String.concat "," (List.map fst (P1741.custom_tools [ff1741 "f1741"; ff1741 "g1741"] ["text"])));
  p1741 "custom" (String.concat "," (List.map fst (P1741.custom_tools [ff1741 "f1741"] [])));
  p1741 "custom" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[ff1741 "f1741"]; freeform_formats=["grammar1741"; "text"] });
  p1741 "custom" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[tool1741 "g1741"; ff1741 "f1741"]; freeform_formats=["text"] });
  p1741 "custom" (body1741 { (req1741 [P1741.User "u"; asst1741 ~calls1741:[call1741 "c1" "f1741" (obj1741 [("input",str1741 "hi1741")])] ()]) with P1741.tools=[ff1741 "f1741"]; freeform_formats=["text"] });
  p1741 "tail" (body1741 (req1741 ~provider1741:"openrouter" ~base_url1741:"https://example.org/v1741" ~model1741:"org1741/m1741" [P1741.User "u"]));
  p1741 "tail" (js1741 (Message.Array [Message.Array [Message.Int 1741]; Message.Null; str1741 "y1741"]));
  p1741 "tail" (seq1741 ["{\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late1741\"}}"]);
  p1741 "tail" (usage1741 (P1741.map_usage (Some (obj1741 [("cost",Message.Float 1.741);("prompt_tokens",Message.Int 3482)]))));
  p1741 "tail" (fr1741 "length1741");
  p1741 "tail" (P1741.audio_format "audio/ogg; codecs=opus1741");
  p1741 "tail" (try1741 (fun () -> P1741.lower_message (P1741.User_content [med1741 (url1741 "image/png" "http://i"); text1741 "cap1741"])));
  p1741 "tail" (body1741 { (req1741 [P1741.User "u"]) with P1741.tools=[tool1741 "f1741"]; parallel_tool_calls=Some false; tool_choice=Some P1741.None_choice })
   );
   let all1741 = List.rev !collected1741 in
   let slice1741 a1741 b1741 =
     List.filteri (fun i1741 _ -> i1741 >= a1741 && i1741 < b1741) all1741
   in
   check "D1741 1 consts rev"
     (slice1741 0 8 =
      [
        "/chat/completions|https://api.openai.com/v1|openai-chat";
        "{\"model\":\"1741@Model:1741;z=3482\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1741.38";
        "-1.741";
        "1741000000000.0";
        "-348200000000000.0";
        "1741.35";
        "1.97626e-323" ])
   ;
   check "D1741 2 js float 6"
     (slice1741 8 16 =
      [
        "1.741e-307";
        "2.22507e-308";
        "174100";
        "1741.5";
        "1741000.0";
        "17410001741";
        "174100.0";
        "-0.1741" ])
   ;
   check "D1741 3 mj '2e'"
     (slice1741 16 24 =
      [
        "0.0";
        "0.0";
        "5";
        "1741";
        "0";
        "-1.741e+06";
        "1.741e-06";
        "2.71828" ])
   ;
   check "D1741 4 jom 5.49174113482174123"
     (slice1741 24 32 =
      [
        "nan";
        "-inf";
        "1741.17";
        "-1.74117e+23";
        "{\"bb1741\":1741,\"aa1741\":null}";
        "None";
        "None";
        "None" ])
   ;
   check "D1741 5 native header"
     (slice1741 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "None";
        "\"deep1741\"";
        "opus1741";
        "opus1741" ])
   ;
   check "D1741 6 audio audio/xx-aac1741"
     (slice1741 40 48 =
      [
        "vnd.opus1741";
        "Opus1741";
        "opus";
        "opus";
        "ogg; codecs=1741";
        "audio1741";
        "";
        " " ])
   ;
   check "D1741 7 media"
     (slice1741 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jxl1741;base64,enoxNzQx\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/bmp1741;base64,Qk0=\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1741\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/mov1741;base64,enoxNzQx\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/csv1741";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1741 8 media"
     (slice1741 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxNzQx\",\"format\":\"aac1741\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"T2dn\",\"format\":\"opus1741\"}}";
        "\"a1741b1741\"";
        "[{\"type\":\"text\",\"text\":\"m1741\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}}]";
        "[]";
        "\"\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"after1741\"}]" ])
   ;
   check "D1741 9 luc"
     (slice1741 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"x1741\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"text\",\"text\":\"b1741\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":\"1741\"}}]";
        "<system-update>\010&amp;1741;\010</system-update>";
        "<system-update>\010\"1741\" &amp; 'x'\010</system-update>";
        "<system-update>\010&amp;quot;1741&amp;quot;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\r1741\"}";
        "{\"role\":\"user\",\"content\":\"\\t u1741 \\n\"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n  \\n</system-update>\"}" ])
   ;
   check "D1741 10 wrap lower"
     (slice1741 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1741\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1741i1741\"}";
        "{\"role\":\"user\",\"content\":\"u1741\"}";
        "{\"role\":\"assistant\",\"content\":\"a1741\",\"reasoning_content\":\"r1741\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1741\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1741\",\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"arguments\":\"[1741]\"}}]}" ])
   ;
   check "D1741 11 assistant"
     (slice1741 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"n1741\\\":\\\"v1741\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"17.41\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"false\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"hi1741\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":null}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":{}}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1741\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"x1741\",\"content\":\"r1741\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\" \",\"content\":\" \"}" ])
   ;
   check "D1741 12 toolcontent"
     (slice1741 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1741 tail\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1741\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":[{\"type\":\"text\",\"text\":\"s1741\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":\"c1741\"}" ])
   ;
   check "D1741 13 cached"
     (slice1741 96 104 =
      [
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1741\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"a1741\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"b1741\"}]}";
        "{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"t1741\",\"cache_control\":{\"type\":\"ephemeral\"}}],\"reasoning_content\":\"r1741\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"r1741\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1741\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"a1741\\nb1741\"}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"<system-update>\\nx1741\\n</system-update>\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1741 14 has tool"
     (slice1741 104 112 =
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
   check "D1741 15 contains"
     (slice1741 112 120 =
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
   check "D1741 16 detect"
     (slice1741 120 128 =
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
   check "D1741 17 explicit"
     (slice1741 128 136 =
      [
        "none";
        "none";
        "all";
        "a1741@1/0";
        "@0/3";
        "@0/2";
        "@1/2";
        "system:text" ])
   ;
   check "D1741 18 abstract"
     (slice1741 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-";
        "1/1/1";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1741 19 cache"
     (slice1741 144 152 =
      [
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":1741,\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":1.741,\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":1.741,\"frequency_penalty\":1.741,\"presence_penalty\":-1.741,\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":1741,\"stop\":[\"b1741\"],\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"low1741\",\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":true}" ])
   ;
   check "D1741 20 body opts"
     (slice1741 152 160 =
      [
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"prompt_cache_key\":\"k1741\",\"verbosity\":\"low1741\",\"service_tier\":\"default1741\",\"metadata\":{\"k1741\":\"v1741\"},\"safety_identifier\":\"s1741\"}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"g1741\", which is not one of the request's tools" ])
   ;
   check "D1741 21 body tools"
     (slice1741 160 168 =
      [
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"\",\"description\":\"\",\"parameters\":null,\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"description\":\"d\",\"parameters\":{}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"system\",\"content\":\"s1741\"},{\"role\":\"user\",\"content\":\"u1741\"},{\"role\":\"assistant\",\"content\":\"a1741\"},{\"role\":\"user\",\"content\":\"v1741\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\\n<system-update>\\nx1741\\n</system-update>\"},{\"role\":\"user\",\"content\":\"v1741\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"system\",\"content\":\"s1741\"},{\"role\":\"user\",\"content\":\"<system-update>\\nx1741\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"system\",\"content\":\"\"},{\"role\":\"system\",\"content\":\"s1741\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1741 22 body msgs"
     (slice1741 168 176 =
      [
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"raw\",\"include_reasoning\":false,\"user\":\"u1741\"}";
        "{\"model\":\"gpt-oss-1741b\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"assistant\",\"content\":\"t1741\",\"reasoning\":\"r1741\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1741\"},{\"role\":\"user\",\"content\":\"u1741\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg=m1741 status=None code=None body=None http=None retry=None cause=None";
        "problem=internal msg= status=Some 1741 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=Rate limit exceeded1741 status=None code=None body=None http=None retry=None cause=None";
        "problem=quota msg=insufficient quota1741 status=Some 402 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1741 23 classify"
     (slice1741 176 184 =
      [
        "problem=internal msg=m status=Some 1741 code=Some invalid api key1741 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1741 code=Some model not found1741 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1741 code=None body=None http=None retry=Some 1741 cause=None";
        "problem=internal msg=m status=Some 1741 code=None body=None http=https://api.openai.com/v1741/1741/retry-after=1741 retry=None cause=None";
        "problem=internal msg=Context length exceeded1741 status=Some 1741 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1741 status=Some 1741 code=None body=None http=https://c1741/1741/ retry=None cause=None";
        "problem=internal msg=m1741b status=Some 1741 code=None body=None http=https://d1741/-1741/z1741=w retry=None cause=None";
        "true" ])
   ;
   check "D1741 24 http ci"
     (slice1741 184 192 =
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
   check "D1741 25 finish eos"
     (slice1741 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1758.41";
        "Some 0.";
        "None";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-" ])
   ;
   check "D1741 26 usage"
     (slice1741 200 208 =
      [
        "in=Some 1741. out=Some 1741. nonc=Some 1741. cr=None cw=None rs=None tot=Some 3482. cost=None src=-";
        "in=Some 1741. out=None nonc=Some 0. cr=Some 1741. cw=None rs=None tot=Some 1741. cost=None src=-";
        "in=None out=Some 1741. nonc=None cr=None cw=None rs=Some 1741. tot=Some 1741. cost=None src=-";
        "in=Some 1741.9 out=None nonc=Some 1741.9 cr=None cw=None rs=None tot=Some 1741.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.741 src=provider";
        "reasoning_content=r1741";
        "reasoning=r1741";
        "reasoning=r1741" ])
   ;
   check "D1741 27 reasoning"
     (slice1741 208 216 =
      [
        "None";
        "Some T1741";
        "None";
        "None";
        "None";
        "Ok[2] Tool_input_start e1741 g1741 | Tool_input_delta e1741 g1741 {} ;; Ok[3] Tool_input_end e1741 g1741 | Tool_call e1741 g1741 {} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 no1741 ;; Ok[2] Text_end text-0 | Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1741 28 step"
     (slice1741 216 224 =
      [
        "Error problem=unknown msg=boom1741 status=None code=Some c1741 body=Some {\"error\":{\"message\":\"boom1741\",\"code\":\"c1741\"}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1741 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1741 | Text_start text-0 | Text_delta text-0 a1741 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1741 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 3482. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 3482. cost=None src=-" ])
   ;
   check "D1741 29 step usage"
     (slice1741 224 232 =
      [
        "Ok[3] Raw {\"choices\":[{\"delta\":{\"content\":\"a1741\"},\"finish_reason\":\"stop\"}]} | Text_start text-0 | Text_delta text-0 a1741 ;; Ok[3] Raw \"[DONE]\" | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1741 ;; Ok[2] Reasoning_end reasoning-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1741 ;; Ok[2] Text_end text-0 | Finish unknown raw=eos1741 usage=None ;; finish: Ok[1] Finish unknown raw=eos1741 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1741 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 17.41 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 17.41 src=provider";
        "Ok[2] Tool_input_start d1741 g1741 | Tool_input_delta d1741 g1741 {\"y\":1741} ;; Ok[3] Tool_input_end d1741 g1741 | Tool_call d1741 g1741 {\"y\":1741} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1741 f1741 | Tool_input_delta c1741 f1741 {} | Tool_input_delta c1741 f1741 {} ;; Ok[3] Tool_input_end c1741 f1741 | Tool_input_error c1741 f1741 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1741 30 step tools"
     (slice1741 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1741 f1741 | Tool_input_delta c1741 f1741 not json1741 ;; Ok[3] Tool_input_end c1741 f1741 | Tool_input_error c1741 f1741 raw=not json1741 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1741 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1741 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1741 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1741 status=None code=None body=Some {\"error\":{\"message\":\"boom1741\"}} http=None retry=None cause=None" ])
   ;
   check "D1741 31 sse"
     (slice1741 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1741 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1741 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1741";
        "f1741,g1741";
        "";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1741\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"custom\",\"custom\":{\"name\":\"f1741\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1741\",\"input\":\"hi1741\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1741\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1741 32 tail"
     (slice1741 248 256 =
      [
        "{\"model\":\"org1741/m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[[1741],null,\"y1741\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1741 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late1741 status=None code=None body=Some {\"error\":{\"message\":\"late1741\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=Some 3482. out=None nonc=Some 3482. cr=None cw=None rs=None tot=Some 3482. cost=Some 1.741 src=provider";
        "unknown";
        "ogg; codecs=opus1741";
        "{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"cap1741\"}]}";
        "{\"model\":\"m1741\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1741\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":false}" ]))
  ;
  (* D1742 Provider_gemini four-hundred-tenth
     deep boundary remainder: rotation D1739
     Provider_gemini four-hundred-ninth/D1740
     Ai_core four-hundred-tenth/D1741
     Provider_openai four-hundred-tenth, this
     Provider_gemini four-hundred-tenth, next
     D1743 Ai_core four-hundred-eleventh;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1739-D1741 delivered awaiting
     muse booking, no pause.
     explore measured Provider_gemini
     1117 lines with four hundred and nine prior
     faces still has a full remainder (181/256
     values differ from D1739 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     four-hundred-tenth is taken. Pins flipped
     spellings/shapes (1742/3484 numerics, gen1742
     flips 215/215 gen574 pairs reverse b->a,
     same base as D1736 direction, opposite D1739,
     measured forward missing 214
     reverse missing 0,
     four-tier forward+single best 213 pair0
     reverse+single best 1 pair0,
     unique no-exception zero tier reverse,
     no-exception tier applied,
     no exception:
     gemini-2.055/gemini-2.505 present
     x1 each in body1739, reverse flip removes them
     and reintroduces gemini-2.050/gemini-2.500;
     32768/32767/131072/131073 present, reverse flip
     reintroduces 16384/16383/65536/65537;
     trailing gemini-2.5.17391 in body1739,
     ren+reverse-flip lands gemini-2.5.17420;
     pi/e/DBL_MAX/DBL_MIN absent and
     placeholder-protected, compound 1739.1739
     and 3478.1739 forms placeholder-guarded in ren,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/1/2/n/r/t,
     numeric-derived ren, see gen1742.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1739 spellings.
     (1742/3484 numerics pinned as-is).
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256 values).
     Residuals pinned as-is
     for muse ruling: report.md. *)
  (let module M1742 = struct
   module G1742 = Provider_gemini let js1742 = Provider_openai.json_to_string let obj1742 f1742 = Message.Object f1742
   let str1742 s1742 = Message.String s1742 let b1742 = string_of_bool
   let asset1742 source1742 media_type1742 : Ai_core.Media.asset = { source = source1742; media_type = media_type1742 }
   let url1742 url media_type1742 = asset1742 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1742 let ref1742 provider id media_type1742 =
   asset1742 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1742 let b64_1742 data media_type1742 =
   asset1742 (Ai_core.Media.Base64 { data; media_type = media_type1742 }) media_type1742
   let bytes1742 data media_type1742 = asset1742 (Ai_core.Media.Bytes { data; media_type = media_type1742 })
   media_type1742 let try1742 f1742 = try js1742 (f1742 ()) with Failure m1742 -> "Failure: " ^ m1742
   let req1742 ?(model1742 = "gemini-3-pro") msgs1742 =
   G1742.default_request ~provider:"google" ~model:model1742 msgs1742 let contents1742 ?model1742 msgs1742 =
   js1742 (Message.Array (G1742.lower_contents (req1742 ?model1742 msgs1742))) let call1742 id1742 name1742 ?signature1742
   ?(input1742 = obj1742 [ ("a", Message.Int 1) ]) () : G1742.tool_call =
   { id = id1742; name = name1742; input = input1742; signature = signature1742 }
   let asst1742 ?(text1742 = "") ?text_signature1742 ?reasoning1742 ?reasoning_signature1742 ?(tool_calls1742 = []) () =
   G1742.Assistant { text = text1742; text_signature = text_signature1742;
   reasoning = reasoning1742; reasoning_signature = reasoning_signature1742; tool_calls = tool_calls1742 }
   let mcp1742 asset1742 = Ai_core.Content_part.Media { asset = asset1742; filename = None; native = None }
   let tcp1742 t1742 = Ai_core.Content_part.Text t1742 let tool1742 name1742 : G1742.tool =
   Provider_openai.make_tool ~name:name1742 ~description:("d-" ^ name1742)
   ~input_schema:(obj1742 [ ("type", str1742 "object") ]) () let err1742 (e1742 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1742.problem e1742.message
   (match e1742.status with None -> "-" | Some i1742 -> string_of_int i1742) (Option.value e1742.code ~default:"-")
   (Option.value e1742.body ~default:"-") (Option.value e1742.cause ~default:"-") let native1742 = function
   | None -> "None" | Some l1742 -> String.concat "," (List.map (fun (k1742, v1742) -> k1742 ^ "=" ^ js1742 v1742) l1742)
   let usage1742 = function | None -> "None" | Some u1742 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1742.Turn.inputTokens with
   | None -> "-" | Some f1742 -> string_of_float f1742) (match u1742.outputTokens with
   | None -> "-" | Some f1742 -> string_of_float f1742) (match u1742.nonCachedInputTokens with
   | None -> "-" | Some f1742 -> string_of_float f1742) (match u1742.cacheReadInputTokens with
   | None -> "-" | Some f1742 -> string_of_float f1742) (match u1742.reasoningTokens with
   | None -> "-" | Some f1742 -> string_of_float f1742) (match u1742.totalTokens with
   | None -> "-" | Some f1742 -> string_of_float f1742) (match u1742.cost_usd with
   | None -> "-" | Some f1742 -> string_of_float f1742) (Option.value u1742.cost_source ~default:"-")
   let norm_id1742 id1742 = if String.length id1742 > 5 && String.sub id1742 0 5 = "tool_" then "tool_GEN" else id1742
   let ev1742 = function | Turn.Text_start t1742 -> "Text_start " ^ t1742.id | Turn.Text_delta t1742 ->
   "Text_delta " ^ t1742.id ^ " " ^ t1742.text ^ " native=" ^ native1742 t1742.native
   | Turn.Text_end t1742 -> "Text_end " ^ t1742.id ^ " native=" ^ native1742 t1742.native
   | Turn.Reasoning_start t1742 -> "Reasoning_start " ^ t1742.id | Turn.Reasoning_delta t1742 ->
   "Reasoning_delta " ^ t1742.id ^ " " ^ t1742.text ^ " native=" ^ native1742 t1742.native | Turn.Reasoning_end t1742 ->
   "Reasoning_end " ^ t1742.id ^ " native=" ^ native1742 t1742.native | Turn.Tool_call t1742 ->
   "Tool_call " ^ norm_id1742 t1742.id ^ " " ^ t1742.name ^ " " ^ js1742 t1742.input
   ^ " native=" ^ native1742 t1742.native | Turn.Finish t1742 ->
   "Finish " ^ Turn.finish_reason_to_string t1742.finish.reason
   ^ " raw=" ^ Option.value t1742.finish.raw ~default:"-" ^ " usage=" ^ usage1742 t1742.usage
   ^ " native=" ^ native1742 t1742.native | Turn.Raw r1742 -> "Raw " ^ js1742 r1742 | _ -> "Other" let evs1742 = function
   | Error e1742 -> "Error " ^ err1742 e1742 | Ok es1742 -> Printf.sprintf "Ok[%d] %s" (List.length es1742)
   (String.concat " | " (List.map ev1742 es1742))
   let step1_1742 payload1742 = evs1742 (G1742.step (G1742.create_parser ()) payload1742) let seq1742 payloads1742 =
   let parser1742 = G1742.create_parser () in
   let steps1742 = List.map (fun p1742 -> evs1742 (G1742.step parser1742 p1742)) payloads1742 in
   String.concat " ;; " steps1742 ^ " ;; finish: " ^ evs1742 (Ok (G1742.finish_events parser1742))
   let seqnr1742 items1742 = let parser1742 = G1742.create_parser () in let steps1742 = List.map (fun item1742 ->
   match item1742 with | `S s1742 -> evs1742 (G1742.step parser1742 s1742)
   | `N -> "next:" ^ evs1742 (Ok (G1742.next_request parser1742))) items1742 in String.concat " ;; " steps1742
   ^ " ;; finish: " ^ evs1742 (Ok (G1742.finish_events parser1742)) let cand1742 parts1742 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1742 let gen1742 r1742 =
   js1742 (Option.value (G1742.generation_config r1742) ~default:Message.Null)
   let body1742 r1742 = js1742 (G1742.body r1742) let contains1742 needle1742 hay1742 =
   let n1742 = String.length needle1742 and h1742 = String.length hay1742 in let rec go1742 i1742 = i1742 + n1742 <= h1742
   && (String.sub hay1742 i1742 n1742 = needle1742 || go1742 (i1742 + 1)) in go1742 0 let collected1742 = ref []
   let p1742 _label1742 value1742 = let buf1742 = Buffer.create (String.length value1742) in String.iter (function
   | '\n' -> Buffer.add_string buf1742 "\\n" | '\t' -> Buffer.add_string buf1742 "\\t"
   | '\r' -> Buffer.add_string buf1742 "\\r" | c1742 -> Buffer.add_char buf1742 c1742) value1742;
   collected1742 := Buffer.contents buf1742 :: !collected1742
   let () =
   (* A path consts (8) *)
   p1742 "path slash" (G1742.path "m1742:x"); p1742 "path paren" (G1742.path "m1742{y}");
   p1742 "path star" (G1742.path "m1742@x"); p1742 "path dquote" (G1742.path "m1742~q");
   p1742 "path models nested" (G1742.path "models/m1742/");
   p1742 "consts base sentinel min" (G1742.default_base_url ^ "@" ^ string_of_int (G1742.min_thinking_budget - 1742)
   ^ "@" ^ G1742.skip_thought_signature_validator);
   p1742 "native keys order" (String.concat "|" G1742.native_keys);
   p1742 "lower starts edges" (G1742.lower "1742GeMiNi" ^ " " ^ b1742 (G1742.starts_with "gemini" "gemini-1742")
   ^ " " ^ b1742 (G1742.starts_with "g" "") ^ " " ^ b1742 (G1742.starts_with "g" "g1742"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1742 ("routes " ^ m) (b1742 (G1742.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash-1742x"; "gemini-2.5-pro1742x"; "gemini-2.5_flash-1742"; "gemini-2.5@1742";
   "gemini-2.5#1742"; "gemini-2.5$1742"; "gemini-2.5*1742"; "gemini-2.5!1742";
   "gemini-2.5.17420"; "gemini-2.51"; "gemini-2.500"; "gemini-2.050";
   "gemini-live-2.5-flash1742"; "gemini-1742-2.5-live"; "GEMINI-2.5-PRO"; "gemini-2.5\r1742" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1742 ("omits " ^ m) (b1742 (G1742.omits_function_call_ids m)))
   [ "gemini-6"; "gemini-14"; "gemini-15"; "gemini-21";
   "gemini-1742-flash"; "gemini-00003"; "gemini-live-6"; "gemini-live-14";
   "gemini-live-1742-flash"; "gemma-5"; "gemini-3484-pro"; " gemini-1742";
   "gemini-3.000"; "gemini-31-pro"; "gemini-3-flash1742"; "gemini-live-3-flash-1742" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1742 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1742.fit_thinking_budget b m)))
   [ (3484, Some 563); (1742, Some 1145); (1742, Some 573); (1742, Some 563);
   (16384, None); (16383, None); (-1742, Some 3484); (4, Some 1742);
   (1742, Some (-1742)); (65536, Some 65536); (65537, None); (9, Some 13) ];
   (* E escape wrap text tool config (16) *)
   p1742 "escape quotes" (G1742.escape_system_update_text "'1742'&");
   p1742 "escape double amp" (G1742.escape_system_update_text "&lt;1742&gt;");
   p1742 "wrap space only" (String.escaped (G1742.wrap_system_update "\t"));
   p1742 "wrap crlf" (String.escaped (G1742.wrap_system_update "a1742\tb1742\t"));
   p1742 "text part sig empty" (js1742 (G1742.text_part ~signature:"\n" "v1742"));
   p1742 "text part empty sig" (js1742 (G1742.text_part ~signature:"" "x1742"));
   p1742 "lower tool schema string" (js1742 (G1742.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(obj1742 [ ("n1742", Message.Int 1742) ]) ())));
   p1742 "lower tool schema null" (js1742 (G1742.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:Message.Null ())));
   p1742 "lower tool schema float" (js1742 (G1742.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Float (-17.42)) ())));
   p1742 "tool config required" (js1742 (G1742.lower_tool_config (G1742.Function "")));
   p1742 "tool config none" (js1742 (G1742.lower_tool_config G1742.None_choice));
   p1742 "tool config function spaces" (js1742 (G1742.lower_tool_config G1742.Required));
   p1742 "escape unicode lt" (G1742.escape_system_update_text "1742>\240\159\152\128");
   p1742 "wrap nested tags" (G1742.wrap_system_update "</system-update>1742<system-update>");
   p1742 "lower tool desc empty" (js1742 (G1742.lower_tool
   (Provider_openai.make_tool ~name:"" ~description:"d1742" ~input_schema:(obj1742 [ ("type", str1742 "1742") ]) ())));
   p1742 "lower content part text" (js1742 (G1742.lower_content_part (tcp1742 "x1742")));
   (* F media part (16) *)
   p1742 "media video Gs mixed" (try1742 (fun () -> G1742.media_part (url1742 "gs://b1742/v1742.mov" "video/quicktime")));
   p1742 "media image https url" (try1742 (fun () -> G1742.media_part (url1742 "https://h1742/i1742.png#1742" "image/png")));
   p1742 "media pdf http url" (try1742 (fun () -> G1742.media_part (url1742 "http://h1742/a1742.flac" "audio/flac")));
   p1742 "media data uri video" (try1742 (fun () -> G1742.media_part (url1742 "data:video/mp4;base64,AA1742" "video/mp4")));
   p1742 "media ref google video" (try1742 (fun () -> G1742.media_part (ref1742 "google" "files/1742" "video/mp4")));
   p1742 "media bytes wav" (try1742 (fun () -> G1742.media_part (bytes1742 "GIF1742" "image/gif")));
   p1742 "media b64 pdf" (try1742 (fun () -> G1742.media_part (b64_1742 "BB1742" "application/pdf")));
   p1742 "media url audio mp3" (try1742 (fun () -> G1742.media_part (url1742 "gs://b1742/a1742.ogg" "audio/ogg")));
   p1742 "media type svg" (try1742 (fun () -> G1742.media_part (b64_1742 "AA1742" "image/svg+xml")));
   p1742 "media type empty" (try1742 (fun () -> G1742.media_part (b64_1742 "" "image/png")));
   p1742 "media type slash only" (try1742 (fun () -> G1742.media_part (b64_1742 "AA1742" "image/")));
   p1742 "media bytes empty video" (try1742 (fun () -> G1742.media_part (bytes1742 "x1742" "audio/wav")));
   p1742 "media ref other provider" (try1742 (fun () -> G1742.media_part (ref1742 "openai" "file-1742" "image/png")));
   p1742 "media gs pdf url" (try1742 (fun () -> G1742.media_part (url1742 "gs://b1742/d1742.txt" "text/plain")));
   p1742 "media b64 webp" (try1742 (fun () -> G1742.media_part (b64_1742 "AA1742" "image/webp")));
   p1742 "media video gs query" (try1742 (fun () -> G1742.media_part (url1742 "gs://b1742/v1742.webm" "video/webm")));
   (* G contents basic system (20) *)
   p1742 "contents system only" (contents1742 [ G1742.System "s1742"; G1742.User "u1742"; G1742.System "t1742" ]);
   p1742 "contents user assistant" (contents1742 [ G1742.User "u1742"; asst1742 ~text1742:"a1742" () ]);
   p1742 "contents reasoning sig" (contents1742 [ asst1742 ~reasoning1742:"r1742" ~reasoning_signature1742:"rs1742" () ]);
   p1742 "contents text sig reasoning sig" (contents1742 [ asst1742 ~text1742:"t1742" ~text_signature1742:"ts1742" () ]);
   p1742 "contents user content media only" (contents1742
   [ G1742.User_content [ tcp1742 "x1742"; mcp1742 (b64_1742 "AA1742" "image/png") ] ]);
   p1742 "contents assistant content text only" ((try contents1742 [ G1742.Assistant_content [ tcp1742 "a1742"; mcp1742 (b64_1742 "AA1742" "image/png") ] ] with Failure m1742 -> "Failure: " ^ m1742));
   p1742 "contents result then assistant" (contents1742
   [ G1742.User "u1742"; G1742.Tool_result { id = "c1742"; name = "f"; content = "r1742" } ]);
   p1742 "contents system user system user" (contents1742
   [ asst1742 ~text1742:"a1742" (); G1742.System "s1742"; G1742.User "u1742" ]);
   p1742 "contents reasoning sig only empty" (contents1742 [ asst1742 ~text1742:"" ~reasoning1742:"" () ]);
   p1742 "contents empty assistant" (contents1742 [ asst1742 () ]);
   p1742 "contents user spaces" (contents1742 [ G1742.User "   " ]);
   p1742 "contents system tab merge" (contents1742 [ G1742.System "\t1742\r" ]);
   p1742 "contents two results diff" (contents1742
   [ G1742.Tool_result { id = "c1"; name = "f"; content = "r1742" };
   G1742.Tool_result { id = "c2"; name = "g1742"; content = "s1742" } ]);
   p1742 "contents user content empty" (contents1742 [ G1742.User_content [ tcp1742 "" ] ]);
   p1742 "contents assistant content empty" (contents1742 [ G1742.Assistant_content [ tcp1742 "" ] ]);
   p1742 "contents live3 call keep" (contents1742 ~model1742:"gemini-3-flash"
   [ asst1742 ~tool_calls1742:[ call1742 "id1742" "f" () ] () ]);
   p1742 "contents gemini2 call omit" (contents1742 ~model1742:"gemini-2.5-flash"
   [ asst1742 ~tool_calls1742:[ call1742 "id1742" "f" () ] () ]);
   p1742 "contents user emoji" (contents1742 [ G1742.User "\240\159\152\1281742 <x>" ]);
   p1742 "contents system tags" (contents1742 [ G1742.System " 1742 " ]);
   p1742 "contents assistant text spaces" (contents1742 [ asst1742 ~text1742:"\t1742\n" () ]);
   (* H calls results tool content (24) *)
   p1742 "calls four unsigned" (contents1742 [ asst1742 ~tool_calls1742:
   [ call1742 "c1" "a" (); call1742 "c2" "b" (); call1742 "c3" "c" (); call1742 "c4" "d" () ] () ]);
   p1742 "calls signed first only" (contents1742 [ asst1742 ~tool_calls1742:
   [ call1742 "c1" "a" ~signature1742:"s1742" (); call1742 "c2" "b" (); call1742 "c3" "c" () ] () ]);
   p1742 "calls signed last only" (contents1742 [ asst1742 ~tool_calls1742:
   [ call1742 "c1" "a" ~signature1742:"" (); call1742 "c2" "b" ~signature1742:"s1742" () ] () ]);
   p1742 "call input string" (contents1742 [ asst1742 ~tool_calls1742:[ call1742 "c1742" "f" ~input1742:(str1742 "") () ] () ]);
   p1742 "call input int" (contents1742 [ asst1742 ~tool_calls1742:[ call1742 "c1742" "f" ~input1742:(Message.Float 17.42) () ] () ]);
   p1742 "call input bool" (contents1742 [ asst1742 ~tool_calls1742:[ call1742 "c1742" "f" ~input1742:(Message.Bool false) () ] () ]);
   p1742 "call input nested array" (contents1742 [ asst1742 ~tool_calls1742:[ call1742 "c1742" "f"
   ~input1742:(obj1742 [ ("x1742", Message.Array [ Message.Int 3484 ]) ]) () ] () ]);
   p1742 "result spaces content" (contents1742 [ G1742.Tool_result { id = "c1742"; name = "f"; content = "" } ]);
   p1742 "result json like" (contents1742 [ G1742.Tool_result { id = "c1742"; name = "f"; content = "[1742]" } ]);
   p1742 "results same id diff name" (contents1742
   [ G1742.Tool_result { id = "c1742"; name = "f"; content = "r1742" };
   G1742.Tool_result { id = "c1742"; name = "f"; content = "s1742" } ]);
   p1742 "tool content media only modern" (contents1742 [ G1742.Tool_result_content { id = "c1742"; name = "f";
   content = [ tcp1742 ""; mcp1742 (b64_1742 "AA1742" "image/png") ] } ]);
   p1742 "tool content legacy text only" (contents1742 ~model1742:"gemini-2.5-pro"
   [ G1742.Tool_result_content { id = "c1742"; name = "f"; content = [ mcp1742 (b64_1742 "AA1742" "image/png"); tcp1742 "a1742" ] } ]);
   p1742 "pending flush by user" ((try contents1742 [ G1742.Tool_result_content { id = "c1742"; name = "f";
   content = [ mcp1742 (url1742 "gs://b1742/v1742.mov" "video/quicktime") ] }; G1742.User "next1742" ] with Failure m1742 -> "Failure: " ^ m1742));
   p1742 "pending flush by result" (contents1742 [ G1742.Tool_result_content { id = "c1742"; name = "f";
   content = [ mcp1742 (b64_1742 "AA1742" "image/png") ] };
   G1742.Tool_result { id = "c2"; name = "g"; content = "r1742" } ]);
   p1742 "result omit gemini2" (contents1742 ~model1742:"gemini-2-flash"
   [ G1742.Tool_result { id = "c1742"; name = "f"; content = "r1742" } ]);
   p1742 "result keep gemini3" (contents1742 ~model1742:"gemini-3-pro"
   [ G1742.Tool_result { id = "c1742"; name = "f"; content = "r1742" } ]);
   p1742 "call name unicode" (contents1742 [ asst1742 ~tool_calls1742:[ call1742 "c1742" "f1742.g" () ] () ]);
   p1742 "call id spaces" (contents1742 [ asst1742 ~tool_calls1742:[ call1742 "" "f1742" () ] () ]);
   p1742 "result name empty" (contents1742 [ G1742.Tool_result { id = ""; name = "f1742"; content = "r1742" } ]);
   p1742 "tool content three texts" (contents1742 [ G1742.Tool_result_content { id = "c1742"; name = "f";
   content = [ tcp1742 "a1742"; tcp1742 "b1742"; tcp1742 "c1742" ] } ]);
   p1742 "tool content media text media" (contents1742 [ G1742.Tool_result_content { id = "c1742"; name = "f";
   content = [ mcp1742 (b64_1742 "AA1742" "image/png"); tcp1742 "post1742"; mcp1742 (b64_1742 "BB1742" "image/jpeg") ] } ]);
   p1742 "tool content legacy bytes text" ((try contents1742 ~model1742:"gemini-2.5-flash"
   [ G1742.Tool_result_content { id = "c1742"; name = "f"; content =
   [ mcp1742 (bytes1742 "x1742" "audio/wav"); tcp1742 "tail1742" ] } ] with Failure m1742 -> "Failure: " ^ m1742));
   p1742 "tool content modern ref inline" ((try contents1742 [ G1742.Tool_result_content { id = "c1742"; name = "f";
   content = [ tcp1742 "cap1742"; mcp1742 (ref1742 "google" "files/1742" "image/png") ] } ] with Failure m1742 -> "Failure: " ^ m1742));
   p1742 "calls text reasoning calls" (contents1742 [ asst1742 ~text1742:"t1742" ~reasoning1742:"r1742"
   ~tool_calls1742:[ call1742 "c1" "a" ~signature1742:"s1742" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1742 [ G1742.User "hi1742" ] in
   p1742 "gen temp zero" (gen1742 { req0 with temperature = Some 3.742 });
   p1742 "gen temp negative" (gen1742 { req0 with temperature = Some 0. });
   p1742 "gen top p one" (gen1742 { req0 with top_p = Some 1.742 });
   p1742 "gen top k zero" (gen1742 { req0 with top_k = Some 1742 });
   p1742 "gen seed negative" (gen1742 { req0 with seed = Some 3484 });
   p1742 "gen max zero" (gen1742 { req0 with max_tokens = Some (-1742) });
   p1742 "gen penalties zero" (gen1742 { req0 with frequency_penalty = Some 0.; presence_penalty = Some (-0.) });
   p1742 "gen stop empty list" (gen1742 { req0 with stop = Some [] });
   p1742 "gen stop one empty" (gen1742 { req0 with stop = Some [ "1742" ] });
   p1742 "gen budget zero" (gen1742 { req0 with options = { G1742.default_options with thinking_config =
   Some { G1742.thinking_budget = Some 1742; include_thoughts = Some true; thinking_level = None } } });
   p1742 "gen budget negative" (gen1742 { req0 with options = { G1742.default_options with thinking_config =
   Some { G1742.thinking_budget = Some 3484; include_thoughts = None; thinking_level = Some "high" } } });
   p1742 "gen include false" (gen1742 { req0 with options = { G1742.default_options with thinking_config =
   Some { G1742.thinking_budget = Some 65536; include_thoughts = Some true; thinking_level = Some "medium1742" } } });
   p1742 "gen level high" (gen1742 { req0 with options = { G1742.default_options with thinking_config =
   Some { G1742.thinking_budget = None; include_thoughts = None; thinking_level = Some "HIGH1742" } } });
   p1742 "gen level High caps" (gen1742 { req0 with options = { G1742.default_options with thinking_config =
   Some { G1742.thinking_budget = None; include_thoughts = None; thinking_level = Some " minimal " } } });
   p1742 "gen level empty" (gen1742 { req0 with options = { G1742.default_options with thinking_config =
   Some { G1742.thinking_budget = None; include_thoughts = None; thinking_level = Some "1742" } } });
   p1742 "body cached spaces" (body1742 { req0 with options = { G1742.default_options with cached_content = Some "" } });
   p1742 "body tier flex" (body1742 { req0 with options = { G1742.default_options with service_tier = Some "standard1742" } });
   p1742 "body tier unknown" (body1742 { req0 with options = { G1742.default_options with service_tier = Some "" } });
   p1742 "body labels empty key val" (body1742 { req0 with options = { G1742.default_options with
   labels = [ ("k1742", "v1742"); ("k1742", "w1742") ] } });
   p1742 "body safety array" (body1742 { req0 with options = { G1742.default_options with
   safety_settings = Some (Message.Array [ Message.Int 1742 ]) } });
   p1742 "body safety null" (body1742 { req0 with options = { G1742.default_options with
   safety_settings = Some (str1742 "1742") } });
   p1742 "body safety int" (body1742 { req0 with options = { G1742.default_options with
   safety_settings = Some (Message.Bool false) } });
   p1742 "body system one empty" (body1742 { req0 with system = [ "s1742" ] });
   p1742 "body tools two" (body1742 { req0 with tools = [ tool1742 "f1742" ] });
   p1742 "body choice required no tools" (body1742 { req0 with tool_choice = Some G1742.Required });
   p1742 "body choice auto tools" (body1742 { req0 with tools = [ tool1742 "f1742"; tool1742 "g1742" ]; tool_choice = Some G1742.None_choice });
   p1742 "body model legacy" (body1742 (req1742 ~model1742:"gemini-1742" [ G1742.User "hi1742" ]));
   p1742 "gen all fields" (gen1742 { req0 with max_tokens = Some 1742; temperature = Some 17.42;
   top_p = Some (-1.742); top_k = Some 3484; seed = Some (-3484); stop = Some [ ""; "x1742" ] });
   (* J error of event (16) *)
   let eoe s = err1742 (G1742.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1742 "err code 400 plain" (eoe {|{"error":{"message":"ia1742","code":400,"status":"FAILED_PRECONDITION"}}|});
   p1742 "err code 401" (eoe {|{"error":{"message":"ua1742","code":401,"status":"PERMISSION_DENIED"}}|});
   p1742 "err code 403 plain" (eoe {|{"error":{"message":"pd1742","code":403,"status":"PERMISSION_DENIED1742"}}|});
   p1742 "err code 429 plain" (eoe {|{"error":{"message":"rl1742","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1742 "err code 500 plain" (eoe {|{"error":{"message":"int1742","code":501}}|});
   p1742 "err code 502" (eoe {|{"error":{"message":"bg1742","code":503}}|});
   p1742 "err code 503 no status" (eoe {|{"error":{"message":"de1742","code":504,"status":"UNAVAILABLE"}}|});
   p1742 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1742","code":404}}|});
   p1742 "err message empty" (eoe {|{"error":{"code":400}}|});
   p1742 "err code string numeric" (eoe {|{"error":{"message":"m1742","code":"400"}}|});
   p1742 "err code float" (eoe {|{"error":{"message":"m1742","code":429.9}}|});
   p1742 "err null fields" (eoe {|{"error":true}|});
   p1742 "err empty object" (eoe {|{"error":null}|});
   p1742 "err details message" (eoe {|{"error":{"message":"m1742","code":400,"details":{"x":1742}}}|});
   p1742 "err status lowercase" (eoe {|{"error":{"message":"m1742","code":400,"status":""}}|});
   p1742 "err top level string" (eoe {|1742|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1742.map_finish_reason r tc) in
   p1742 "fin stop no tools" (fin (Some "STOP") true);
   p1742 "fin max tokens tools" (fin (Some "MAX_TOKENS") false);
   p1742 "fin safety no tools" (fin (Some "SAFETY") false);
   p1742 "fin recitation" (fin (Some "RECITATION1742") false);
   p1742 "fin blocklist" (fin (Some "blocklist") true);
   p1742 "fin prohibited content" (fin (Some "PROHIBITED") false);
   p1742 "fin spii" (fin (Some "SPII1742") true);
   p1742 "fin image prohibited" (fin (Some "IMAGE_SAFETY") false);
   p1742 "fin image other" (fin (Some "IMAGE_OTHER1742") false);
   p1742 "fin other" (fin (Some "") false);
   p1742 "fin unspecified no tools" (fin None true);
   p1742 "terminal stop" (match G1742.terminal_finish_reason (Some "STOP") with None -> "none" | Some s -> s);
   p1742 "terminal max tokens" (match G1742.terminal_finish_reason (Some "SAFETY") with None -> "none" | Some s -> s);
   p1742 "terminal other" (match G1742.terminal_finish_reason (Some "OTHER") with None -> "none" | Some s -> s);
   p1742 "terminal none" (match G1742.terminal_finish_reason (Some "1742") with None -> "none" | Some s -> s);
   p1742 "filtered recitation" (b1742 (G1742.content_filtered (Some "RECITATION")));
   p1742 "filtered blocklist" (b1742 (G1742.content_filtered (Some "PROHIBITED_CONTENT")));
   p1742 "filtered spii" (b1742 (G1742.content_filtered (Some "STOP")));
   p1742 "filtered none" (b1742 (G1742.content_filtered None));
   p1742 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1742.error_finish_reasons)
   (List.length G1742.recoverable_finish_reasons) (List.length G1742.content_filter_reasons));
   (* L usage continued (20) *)
   let mu s = usage1742 (G1742.map_usage (Stream.Json.parse_opt s)) in
   p1742 "usage prompt only" (mu {|{"promptTokenCount":1742}|});
   p1742 "usage candidates only" (mu {|{"candidatesTokenCount":1742}|});
   p1742 "usage total only" (mu {|{"totalTokenCount":1742}|});
   p1742 "usage thoughts only" (mu {|{"thoughtsTokenCount":1742}|});
   p1742 "usage cached only" (mu {|{"cachedContentTokenCount":1742}|});
   p1742 "usage tooluse only" (mu {|{"toolUsePromptTokenCount":3484}|});
   p1742 "usage negative prompt" (mu {|{"promptTokenCount":-3484,"candidatesTokenCount":-1742}|});
   p1742 "usage float counts" (mu {|{"promptTokenCount":1742.5,"candidatesTokenCount":3484.5}|});
   p1742 "usage cost string" (mu {|{"cost":"1742","promptTokenCount":1742}|});
   p1742 "usage empty object" (mu {|{}|});
   p1742 "usage null json" (mu {|{"trafficType":"1742","promptTokenCount":3484}|});
   p1742 "usage extra fields" (mu {|{"promptTokenCount":1742,"candidatesTokenCount":1742,"totalTokenCount":1742,"cachedContentTokenCount":3484,"thoughtsTokenCount":3484,"toolUsePromptTokenCount":1742,"cost":17.42}|});
   let cont ss = usage1742 (G1742.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1742 "continued empty" (cont []);
   p1742 "continued single" (cont [ {|{"candidatesTokenCount":1742,"cost":2.742}|} ]);
   p1742 "continued three cost" (cont
   [ {|{"promptTokenCount":1742,"candidatesTokenCount":5}|}; {|{"promptTokenCount":3484,"candidatesTokenCount":6}|};
   {|{"promptTokenCount":1742,"candidatesTokenCount":7}|} ]);
   p1742 "continued prompt last diff" (cont
   [ {|{"promptTokenCount":3484,"cachedContentTokenCount":1742,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":1742,"candidatesTokenCount":2}|} ]);
   p1742 "continued cached sum" (cont
   [ {|{"thoughtsTokenCount":3484,"totalTokenCount":1742}|}; {|{"thoughtsTokenCount":1742,"totalTokenCount":3484}|} ]);
   p1742 "continued thoughts none" (cont
   [ {|{"promptTokenCount":1742,"cost":3.742}|}; {|{"promptTokenCount":3484,"cost":1.742}|} ]);
   p1742 "sum tokens empty" (match G1742.sum_tokens [] with None -> "none" | Some f -> string_of_float f);
   p1742 "sum tokens single neg" (match G1742.sum_tokens [ Some (-1742.) ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1742 "step text finish same" (seq1742
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"hi1742"}]}}]}|} ]);
   p1742 "step call finish same" (seq1742
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"functionCall":{"id":"c1742","name":"f","args":{"x":1742}}},{"text":"post1742"}]}}]}|} ]);
   p1742 "step reasoning only frame" (step1_1742 (cand1742 {|{"text":"t1742","thoughtSignature":"ts1742"}|}));
   p1742 "step two calls same frame" (step1_1742 (cand1742
   {|{"functionCall":{"id":"c1","name":"f","args":{"y":1742}}},{"functionCall":{"id":"c2","name":"g","args":{}}}|}));
   p1742 "step thought sig only part" (step1_1742 (cand1742 {|{"text":"t1742","thought":false,"thoughtSignature":"sig1742"}|}));
   p1742 "step text empty no thought" (seq1742 [ cand1742 {|{"text":"","thought":true}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1742 "step call args string" (step1_1742 (cand1742 {|{"functionCall":{"id":"c1742","name":"f","args":1742}}|}));
   p1742 "step call args int" (step1_1742 (cand1742 {|{"functionCall":{"id":"c1742","name":"f","args":true}}|}));
   p1742 "step call args null" (step1_1742 (cand1742 {|{"functionCall":{"id":"c1742","name":"f","args":"x1742"}}|}));
   p1742 "step call args array" (step1_1742 (cand1742 {|{"functionCall":{"id":null,"name":"f","args":{}}}|}));
   p1742 "step call id numeric" (step1_1742 (cand1742 {|{"functionCall":{"id":"c1742","args":{}}}|}));
   p1742 "step call name numeric" (step1_1742 (cand1742 {|{"functionCall":{"name":"f","args":{}}}|}));
   p1742 "step executable code part" (step1_1742 (cand1742 {|{"codeExecutionResult":{"outcome":"OUTCOME_OK1742","output":"1742"}}|}));
   p1742 "step inline missing mime" (step1_1742 (cand1742 {|{"inlineData":{"mimeType":"image/png"}}|}));
   p1742 "step inline missing data" (step1_1742 (cand1742 {|{"inlineData":{"mimeType":1742,"data":"AA1742"}}|}));
   p1742 "step file data part" (step1_1742 (cand1742 {|{"fileData":{"mimeType":"video/mp4","fileUri":"gs://b1742/v1742.mov"}}|}));
   p1742 "step candidate index" (step1_1742
   {|{"candidates":[{"index":0,"finishReason":"STOP"}]}|});
   p1742 "step finish numeric" (seq1742 [ {|{"candidates":[{"finishReason":null}]}|} ]);
   p1742 "step usage only frame" (seq1742 [ {|{"usageMetadata":{"promptTokenCount":1742}}|} ]);
   p1742 "step feedback other" (seq1742 [ {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1742 "step error code string" (step1_1742 {|{"error":{"message":"m1742","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1742 "step candidates empty" (seq1742 [ {|{"candidates":[]}|} ]);
   p1742 "step candidates null" (seq1742 [ {|{"candidates":null}|} ]);
   p1742 "step top array" (step1_1742 {|{}|});
   p1742 "step top number" (step1_1742 {|"x1742"|});
   p1742 "step role MODEL caps" (step1_1742 {|{"candidates":[{"content":{"role":"MODEL1742","parts":[{"text":"hi1742"}]}}]}|});
   p1742 "step text thought false" (step1_1742 (cand1742 {|{"text":"hi1742","thought":false}|}));
   p1742 "step text thought string" (step1_1742 (cand1742 {|{"functionCall":{"id":"c1742","name":"f","args":{}},"thoughtSignature":"cs1742"},{"text":"hi1742"}|}));
   (* N seq finish next sse (16) *)
   p1742 "seq text then error" (seq1742 [ cand1742 {|{"text":"hi1742"}|};
   {|{"candidates":[{"finishReason":"SAFETY"}]}|} ]);
   p1742 "seq call finish max" (seq1742 [ cand1742 {|{"functionCall":{"id":"c1742","name":"f","args":{}}}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1742 "seq next before any" (seqnr1742 [ `S {|{"text":"hi1742"}|}; `N ]);
   p1742 "seq next after finish" (seqnr1742 [ `N; `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N ]);
   p1742 "sse crlf" (evs1742 (G1742.parse_sse ("data: " ^ cand1742 {|{"text":"hi1742"}|} ^ "\n")));
   p1742 "sse multiline data" (evs1742 (G1742.parse_sse ("id: 1742\ndata: " ^ cand1742 {|{"text":"hi1742"}|} ^ "\n\n")));
   p1742 "sse done marker" (evs1742 (G1742.parse_sse "data: [DONE]\n\n"));
   p1742 "sse empty body" (evs1742 (G1742.parse_sse ""));
   p1742 "sse include raw error" (evs1742 (G1742.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1742\",\"code\":500}}\n\n"));
   p1742 "seq two finishes" (seq1742 [ {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1742 "seq feedback then finish" (seq1742 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1742 "seq usage twice finish" (seq1742
   [ {|{"usageMetadata":{"promptTokenCount":3484,"candidatesTokenCount":2}}|};
   {|{"usageMetadata":{"promptTokenCount":1742,"candidatesTokenCount":1},"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1742 "sse custom route valid" (evs1742 (G1742.parse_sse ~route:"google/generate1742"
   ("data: " ^ cand1742 {|{"text":"hi1742"}|} ^ "\n\n")));
   p1742 "sse custom metadata key" (evs1742 (G1742.parse_sse ~metadata_key:"google1742"
   ("data: " ^ cand1742 {|{"text":"hi1742"}|} ^ "\n\n")));
   p1742 "seq reasoning call sig" (seq1742 [ cand1742 {|{"functionCall":{"id":"c1742","name":"f","args":{}},"thoughtSignature":"cs1742"}|};
   cand1742 {|{"text":"r1742","thought":true,"thoughtSignature":"rs1742"}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1742 "finish events empty parser" (evs1742 (Ok (G1742.next_request (G1742.create_parser ()))))
   end in
   let all1742 = List.rev !M1742.collected1742 in
   let slice1742 a1742 b1742 =
     List.filteri (fun i1742 _ -> i1742 >= a1742 && i1742 < b1742) all1742
   in
   check "D1742 1 path consts"
     (slice1742 0 8 =
      [
        "/models/m1742:x:streamGenerateContent?alt=sse";
        "/models/m1742{y}:streamGenerateContent?alt=sse";
        "/models/m1742@x:streamGenerateContent?alt=sse";
        "/models/m1742~q:streamGenerateContent?alt=sse";
        "/models/models/m1742/:streamGenerateContent?alt=sse";
        "https://generativelanguage.googleapis.com/v1beta@-1230@skip_thought_signature_validator";
        "cachedContent|safetySettings|serviceTier|thinkingConfig";
        "1742gemini true false true" ])
   ;
   check "D1742 2 legacy suffix punct"
     (slice1742 8 16 =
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
   check "D1742 3 legacy version caps"
     (slice1742 16 24 =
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
   check "D1742 4 omits majors"
     (slice1742 24 32 =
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
   check "D1742 5 omits live gemma"
     (slice1742 32 40 =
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
   check "D1742 6 fit escape wrap"
     (slice1742 40 48 =
      [
        "512";
        "572";
        "512";
        "512";
        "16384";
        "16383";
        "-1742";
        "4" ])
   ;
   check "D1742 7 escape tool schema"
     (slice1742 48 56 =
      [
        "512";
        "32768";
        "65537";
        "512";
        "'1742'&amp;";
        "&amp;lt;1742&amp;gt;";
        "<system-update>\\n\\t\\n</system-update>";
        "<system-update>\\na1742\\tb1742\\t\\n</system-update>" ])
   ;
   check "D1742 8 tool config media"
     (slice1742 56 64 =
      [
        "{\"text\":\"v1742\",\"thoughtSignature\":\"\\n\"}";
        "{\"text\":\"x1742\",\"thoughtSignature\":\"\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":{\"n1742\":1742}}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":null}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":-17.42}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"\"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"NONE\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\"}}" ])
   ;
   check "D1742 9 media ref bytes"
     (slice1742 64 72 =
      [
        "1742&gt;\240\159\152\128";
        "<system-update>\\n&lt;/system-update&gt;1742&lt;system-update&gt;\\n</system-update>";
        "{\"name\":\"\",\"description\":\"d1742\",\"parametersJsonSchema\":{\"type\":\"1742\"}}";
        "{\"text\":\"x1742\"}";
        "{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1742/v1742.mov\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1742 10 media types gs"
     (slice1742 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"files/1742\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/gif\",\"data\":\"R0lGMTc0Mg==\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/pdf\",\"data\":\"BB1742\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/svg+xml\",\"data\":\"AA1742\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/\",\"data\":\"AA1742\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDE3NDI=\"}}" ])
   ;
   check "D1742 11 contents system sig"
     (slice1742 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/webp\",\"data\":\"AA1742\"}}";
        "{\"fileData\":{\"mimeType\":\"video/webm\",\"fileUri\":\"gs://b1742/v1742.webm\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1742\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1742\"},{\"text\":\"<system-update>\\nt1742\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1742\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1742\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1742\",\"thought\":true,\"thoughtSignature\":\"rs1742\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1742\",\"thoughtSignature\":\"ts1742\"}]}]" ])
   ;
   check "D1742 12 contents empty lists"
     (slice1742 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"x1742\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1742\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1742\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1742\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1742\"}]},{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1742\"}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1742\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1742\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1742\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"   \"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\t1742\\r\\n</system-update>\"}]}]" ])
   ;
   check "D1742 13 contents omit emoji"
     (slice1742 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1742\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g1742\",\"response\":{\"name\":\"g1742\",\"content\":\"s1742\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1742\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\240\159\152\1281742 <x>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n 1742 \\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\t1742\\n\"}]}]" ])
   ;
   check "D1742 14 calls signed inputs"
     (slice1742 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c4\",\"name\":\"d\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1742\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}}},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1742\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1742\",\"name\":\"f\",\"args\":\"\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1742\",\"name\":\"f\",\"args\":17.42},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1742\",\"name\":\"f\",\"args\":false},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1742\",\"name\":\"f\",\"args\":{\"x1742\":[3484]}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]}]" ])
   ;
   check "D1742 15 call inputs results"
     (slice1742 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"[1742]\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1742\"}}},{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1742\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1742\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1742\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1742\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1742/v1742.mov\"}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"next1742\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1742\"}}]}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1742\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1742\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1742\"}}}]}]" ])
   ;
   check "D1742 16 tool content pending"
     (slice1742 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1742\",\"name\":\"f1742.g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"\",\"name\":\"f1742\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"\",\"name\":\"f1742\",\"response\":{\"name\":\"f1742\",\"content\":\"r1742\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1742\\nb1742\\nc1742\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"post1742\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1742\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1742\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"tail1742\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDE3NDI=\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1742\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1742\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1742\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1742\",\"thought\":true},{\"text\":\"t1742\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1742\"}]}]" ])
   ;
   check "D1742 17 result omit keep"
     (slice1742 128 136 =
      [
        "{\"temperature\":3.742}";
        "{\"temperature\":0.0}";
        "{\"topP\":1.742}";
        "{\"topK\":1742}";
        "{\"seed\":3484}";
        "{\"maxOutputTokens\":-1742}";
        "{\"frequencyPenalty\":0.0,\"presencePenalty\":-0.0}";
        "{\"stopSequences\":[]}" ])
   ;
   check "D1742 18 tool content order"
     (slice1742 136 144 =
      [
        "{\"stopSequences\":[\"1742\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":1742,\"includeThoughts\":true}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":3484,\"includeThoughts\":true,\"thinkingLevel\":\"high\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":65536,\"includeThoughts\":true,\"thinkingLevel\":\"medium1742\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"HIGH1742\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\" minimal \"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"1742\"}}";
        "{\"cachedContent\":\"\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}]}" ])
   ;
   check "D1742 19 gen temp top seed"
     (slice1742 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"serviceTier\":\"standard1742\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"serviceTier\":\"\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"labels\":{\"k1742\":\"v1742\",\"k1742\":\"w1742\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"safetySettings\":[1742]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"safetySettings\":\"1742\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"safetySettings\":false}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"s1742\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1742\",\"description\":\"d-f1742\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1742 20 gen budget level body"
     (slice1742 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1742\",\"description\":\"d-f1742\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1742\",\"description\":\"d-g1742\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"NONE\"}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1742\"}]}]}";
        "{\"maxOutputTokens\":1742,\"temperature\":17.42,\"topP\":-1.742,\"topK\":3484,\"seed\":-3484,\"stopSequences\":[\"\",\"x1742\"]}";
        "problem=invalid-request message=ia1742 status=400 code=FAILED_PRECONDITION body={\"error\":{\"message\":\"ia1742\",\"code\":400,\"status\":\"FAILED_PRECONDITION\"}} cause=-";
        "problem=auth message=ua1742 status=401 code=PERMISSION_DENIED body={\"error\":{\"message\":\"ua1742\",\"code\":401,\"status\":\"PERMISSION_DENIED\"}} cause=-";
        "problem=auth message=pd1742 status=403 code=PERMISSION_DENIED1742 body={\"error\":{\"message\":\"pd1742\",\"code\":403,\"status\":\"PERMISSION_DENIED1742\"}} cause=-";
        "problem=rate-limit message=rl1742 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"rl1742\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-" ])
   ;
   check "D1742 21 body tier labels safety"
     (slice1742 160 168 =
      [
        "problem=internal message=int1742 status=501 code=- body={\"error\":{\"message\":\"int1742\",\"code\":501}} cause=-";
        "problem=internal message=bg1742 status=503 code=- body={\"error\":{\"message\":\"bg1742\",\"code\":503}} cause=-";
        "problem=internal message=de1742 status=504 code=UNAVAILABLE body={\"error\":{\"message\":\"de1742\",\"code\":504,\"status\":\"UNAVAILABLE\"}} cause=-";
        "problem=invalid-request message=cc1742 status=404 code=- body={\"error\":{\"message\":\"cc1742\",\"code\":404}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"code\":400}} cause=-";
        "problem=unknown message=m1742 status=- code=400 body={\"error\":{\"message\":\"m1742\",\"code\":\"400\"}} cause=-";
        "problem=rate-limit message=m1742 status=429 code=- body={\"error\":{\"message\":\"m1742\",\"code\":429.9}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":true} cause=-" ])
   ;
   check "D1742 22 body system tools choice"
     (slice1742 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":null} cause=-";
        "problem=invalid-request message=m1742 status=400 code=- body={\"error\":{\"message\":\"m1742\",\"code\":400,\"details\":{\"x\":1742}}} cause=-";
        "problem=invalid-request message=m1742 status=400 code= body={\"error\":{\"message\":\"m1742\",\"code\":400,\"status\":\"\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=1742 cause=-";
        "tool-calls";
        "length";
        "content-filter";
        "unknown" ])
   ;
   check "D1742 23 error codes status"
     (slice1742 176 184 =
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
   check "D1742 24 error fields top"
     (slice1742 184 192 =
      [
        "SAFETY";
        "OTHER";
        "1742";
        "true";
        "true";
        "false";
        "false";
        "6/3/10" ])
   ;
   check "D1742 25 finish mapping terminal"
     (slice1742 192 200 =
      [
        "in=1742. out=- noncached=1742. cached=- reasoning=- total=1742. cost=- src=-";
        "in=- out=1742. noncached=- cached=- reasoning=- total=1742. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=1742. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1742. total=- cost=- src=-";
        "in=- out=- noncached=- cached=1742. reasoning=- total=- cost=- src=-";
        "in=3484. out=- noncached=3484. cached=- reasoning=- total=3484. cost=- src=-";
        "in=-3484. out=-1742. noncached=-3484. cached=- reasoning=- total=-5226. cost=- src=-";
        "in=1742.5 out=3484.5 noncached=1742.5 cached=- reasoning=- total=5227. cost=- src=-" ])
   ;
   check "D1742 26 filtered usage single"
     (slice1742 200 208 =
      [
        "in=1742. out=- noncached=1742. cached=- reasoning=- total=1742. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=-";
        "in=3484. out=- noncached=3484. cached=- reasoning=- total=3484. cost=- src=-";
        "in=3484. out=5226. noncached=0. cached=3484. reasoning=3484. total=1742. cost=17.42 src=provider";
        "None";
        "in=- out=1742. noncached=- cached=- reasoning=- total=1742. cost=2.742 src=provider";
        "in=1742. out=18. noncached=1742. cached=- reasoning=- total=1760. cost=- src=-";
        "in=3484. out=3. noncached=1742. cached=1742. reasoning=- total=3487. cost=- src=-" ])
   ;
   check "D1742 27 usage combos continued"
     (slice1742 208 216 =
      [
        "in=- out=- noncached=- cached=- reasoning=5226. total=- cost=- src=-";
        "in=1742. out=- noncached=1742. cached=- reasoning=- total=1742. cost=5.484 src=provider";
        "none";
        "-1742.";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1742 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[3] Tool_call c1742 f {\"x\":1742} native=None | Text_start text-0 | Text_delta text-0 post1742 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish tool-calls raw=STOP usage=None native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 t1742 native=google={\"thoughtSignature\":\"ts1742\"}";
        "Ok[2] Tool_call c1 f {\"y\":1742} native=None | Tool_call c2 g {} native=None" ])
   ;
   check "D1742 28 continued sum parser"
     (slice1742 216 224 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 t1742 native=google={\"thoughtSignature\":\"sig1742\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[1] Tool_call c1742 f 1742 native=None";
        "Ok[1] Tool_call c1742 f true native=None";
        "Ok[1] Tool_call c1742 f \"x1742\" native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call tool_GEN f {} native=None" ])
   ;
   check "D1742 29 parser calls args"
     (slice1742 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":1742,\"data\":\"AA1742\"}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=1742. out=- noncached=1742. cached=- reasoning=- total=1742. cost=- src=- native=None";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=SAFETY usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}" ])
   ;
   check "D1742 30 parser parts candidates"
     (slice1742 232 240 =
      [
        "Error problem=rate-limit message=m1742 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"m1742\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1742 native=None";
        "Ok[3] Tool_call c1742 f {} native=google={\"thoughtSignature\":\"cs1742\"} | Text_start text-0 | Text_delta text-0 hi1742 native=None" ])
   ;
   check "D1742 31 seq next sse"
     (slice1742 240 248 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1742 native=None ;; Ok[0]  ;; finish: Ok[2] Text_end text-0 native=None | Finish content-filter raw=SAFETY usage=None native=None";
        "Ok[1] Tool_call c1742 f {} native=None ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1742 native=None";
        "Ok[0] ";
        "Ok[0] " ])
   ;
   check "D1742 32 sse seq text finish"
     (slice1742 248 256 =
      [
        "Error problem=internal message=m1742 status=500 code=- body={\"error\":{\"message\":\"m1742\",\"code\":500}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=in=1742. out=1. noncached=1742. cached=- reasoning=- total=1743. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1742 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1742 native=None";
        "Ok[1] Tool_call c1742 f {} native=google={\"thoughtSignature\":\"cs1742\"} ;; Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1742 native=google={\"thoughtSignature\":\"rs1742\"} ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1742\"} | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1743 Ai_core four-hundred-eleventh
     deep boundary remainder: rotation D1740
     Ai_core four-hundred-tenth/D1741
     Provider_openai four-hundred-tenth/D1742
     Provider_gemini four-hundred-tenth, this
     Ai_core four-hundred-eleventh, next
     D1744 Provider_openai four-hundred-eleventh;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1740-D1742 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with four
     hundred and ten prior faces still has
     a full remainder (167/256 values differ
     from D1740 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1740 with
     1743/3486 values (gen1743 flips 190/190
     gen575 pairs forward a->b, opposite D1740
     base direction, same base as D1737;
     pair142 reverse exception
     per D1740 state, pattern matched in
     normalized spelling value-preserving,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/b/n/r/t/u/x,
     tier missing measured forward-noexc
     2, forward+single best 1 pair142,
     reverse-noexc 186,
     reverse+single best 185 pair0,
     forward-adjusted-noexc 1,
     forward-adjusted+single best 0
     pair142, unique zero tier fwd-adj+exc,
     no no-exception zero tier,
     see gen1743.py):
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
  (let module A1743 = Ai_core in
   let module M1743 = Ai_core.Media in
   let module C1743 = Ai_core.Cache_policy in
   let js1743 = Json.to_string in
   let parse1743 s1743 =
     match Json.parse s1743 with Ok j1743 -> j1743 | Error _ -> failwith s1743
   in
   let b1743 = string_of_bool in
   let mjs1743 =
     let rec go1743 = function
       | Message.Null -> "null"
       | Message.Bool x1743 -> string_of_bool x1743
       | Message.Int i1743 -> string_of_int i1743
       | Message.Float f1743 -> string_of_float f1743
       | Message.String s1743 -> "\"" ^ s1743 ^ "\""
       | Message.Array xs1743 ->
           "[" ^ String.concat "," (List.map go1743 xs1743) ^ "]"
       | Message.Object fs1743 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1743, v1743) -> "\"" ^ k1743 ^ "\":" ^ go1743 v1743) fs1743)
           ^ "}"
     in
     go1743
   in
   let fo1743 = function None -> "None" | Some f1743 -> string_of_float f1743 in
   let hex1743 s1743 =
     String.concat ""
       (List.init (String.length s1743)
          (fun i1743 -> Printf.sprintf "%02x" (Char.code s1743.[i1743])))
   in
   let collected1743 = ref [] in
   let p1743 _label1743 v1743 = collected1743 := v1743 :: !collected1743 in
  (
  (* token *)
  p1743 "sub zero neg" (fo1743 (A1743.subtract_tokens (Some 0.) (Some (-1743.))));
  p1743 "sub inf neginf" (fo1743 (A1743.subtract_tokens (Some neg_infinity) (Some infinity)));
  p1743 "sub nan" (fo1743 (A1743.subtract_tokens (Some nan) (Some nan)));
  p1743 "sub tiny" (fo1743 (A1743.subtract_tokens (Some 3486.) (Some 1743.5)));
  p1743 "sum frac pair" (fo1743 (A1743.sum_tokens [Some 1743.5; Some (-1743.5); None]));
  p1743 "sum big" (fo1743 (A1743.sum_tokens [Some (-1e308); Some (-1e308)]));
  p1743 "sum two none" (fo1743 (A1743.sum_tokens [None; None]));
  p1743 "sum cancel" (fo1743 (A1743.sum_tokens [Some 2.743; Some (-1.743); Some 3486.]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1743 "visible neg o" (string_of_float (A1743.visible_output_tokens (usage (Some 3486.) (Some 3486.))));
  p1743 "visible r half" (string_of_float (A1743.visible_output_tokens (usage (Some (-1743.)) (Some 0.))));
  p1743 "visible neg pos r" (string_of_float (A1743.visible_output_tokens (usage None None)));
  p1743 "visible none r" (string_of_float (A1743.visible_output_tokens (usage (Some 1743.) (Some (-3486.)))));
  (* tool result *)
  p1743 "trv text type" (js1743 (A1743.tool_result_value ~result_type:"error" (Json.String "e1743")));
  p1743 "trv default type" (js1743 (A1743.tool_result_value (Json.Array [Json.Number "1743"])));
  p1743 "trv empty type" (js1743 (A1743.tool_result_value ~result_type:"text" (Json.Bool false)));
  p1743 "trv caps error" (js1743 (A1743.tool_result_value ~result_type:"JSON" (Json.Object [])));
  List.iter (fun s -> p1743 ("is_trv2 "^s) (b1743 (A1743.is_tool_result_value (parse1743 s))))
    [{|{"type":"error","value":null}|}; {|{"type":"json","value":"1743"}|};
     {|{"type":"content","value":1743}|}; {|{"type":"content","value":[{"type":"file","uri":"u1743"}]}|};
     {|{"type":"content","value":[{"type":"text","text":null}]}|};
     {|{"type":true,"value":"x"}|};
     {|false|}; {|1743|}; {|{"type":"json"}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1743 ("san2 "^l) (hex1743 (A1743.sanitize_surrogates s)))
    [("f7","\xf7\x88\x98\xa0");("ed bf trunc2","\xed\xbf\xbf");("c2 80","\xc2\x80");
     ("e0 80 over","\xe0\x80\x80");("f4 8f max","\xf4\x8f\xbf\xbf");
     ("pair min","\xed\xa0\x80\xed\xb0\x80");("high high","a\xed\xa0\x80\xed\xa0\x80b");
     ("cr lf","x\r\ny1743");("vt esc","\x0b\x1b");("heart","\xe2\x9d\xa4")];
  p1743 "sanjson str top" (js1743 (A1743.sanitize_json (Json.String "a1743\xed\xb0\x80")));
  p1743 "sanjson key surrogate" (js1743 (A1743.sanitize_json (Json.Object [("k1743\xed\xa0\x80",Json.String "v1743")])));
  p1743 "sanjson nested arr" (js1743 (A1743.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1743",Json.Array [Json.Object [("c1743",Json.String "\xed\xb0\x801743")]])]])])));
  (* allow *)
  p1743 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1743.Allow.atom lor A1743.Allow.collection) (A1743.Allow.all land A1743.Allow.special) (A1743.Allow.bool land A1743.Allow.str) (lnot 1743) (A1743.Allow.infinity land A1743.Allow.neg_infinity) (A1743.Allow.arr lor A1743.Allow.obj) (A1743.Allow.num land A1743.Allow.bool) (A1743.Allow.str lor A1743.Allow.collection));
  (* repair *)
  List.iter (fun s -> p1743 ("repair2 "^String.escaped s) (String.escaped (A1743.repair_json s)))
    [{|{"i":1743,}|}; "{'j':3486}"; {|"\udc00\ud800"|}; {|"\u1743"|}; "\"a\bb\"";
     "[true,false,]"];
  (* parse_partial *)
  let pp ?allow s = try js1743 (match allow with None -> A1743.parse_partial s | Some a -> A1743.parse_partial ~allow:a s)
    with A1743.Partial_json m -> "Partial:"^m | A1743.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1743 ("pp2 "^String.escaped s) (pp s))
    ["0x1743"; "[1743,3486)"; {|{"a":1743)}|}; "\"x1743\"z"; "[1743:3486]"; "null1743"; "true1743"; "false1743";
     "[.1743]"; "+1743"; "1743e+"; ".1743"; "\"t1743"; "[1743,3486;]"; {|{'a':1743}|};
     "[1743e999]"; "\t[1743]\r"];
  p1743 "pp allow num str2" (pp ~allow:A1743.Allow.num "true");
  p1743 "pp allow str num2" (pp ~allow:A1743.Allow.str "null");
  p1743 "pp allow arr obj2" (pp ~allow:A1743.Allow.arr "{\"a\":1743}");
  p1743 "pp allow obj arr2" (pp ~allow:A1743.Allow.obj "\"s1743\"");
  p1743 "pp allow inf neg2" (pp ~allow:A1743.Allow.infinity "-Infinity");
  p1743 "pp allow neginf pos2" (pp ~allow:A1743.Allow.neg_infinity "Infinity");
  p1743 "pp allow zero arr2" (pp ~allow:0 "true");
  p1743 "pp allow atom arr2" (pp ~allow:A1743.Allow.atom "{\"a\":1743}");
  (* merge *)
  p1743 "merge patch scalar over obj" (js1743 (A1743.merge_json (parse1743 {|{"a":1743}|}) (parse1743 {|{"a":{"b":3486}}|})));
  p1743 "merge arr over arr" (js1743 (A1743.merge_json (parse1743 {|{"a":[1743]}|}) (parse1743 {|{"a":1743}|})));
  p1743 "merge empty obj patch" (js1743 (A1743.merge_json (parse1743 {|{"a":1743}|}) (parse1743 {|{}|})));
  p1743 "merge null base" (js1743 (A1743.merge_json Json.Null (parse1743 {|{"a":1743}|})));
  p1743 "merge deep keep sibling" (js1743 (A1743.merge_json (parse1743 {|{"a":{"b":1743,"c":3486}}|}) (parse1743 {|{"a":{"c":5229}}|})));
  p1743 "merge when in patch only" (js1743 (A1743.merge_json (parse1743 {|{"when":{"x":1743},"a":1743}|}) (parse1743 {|{"a":3486}|})));
  p1743 "merge num base obj patch" (js1743 (A1743.merge_json (Json.String "s1743") (parse1743 {|{"a":1743}|})));
  (* cost_matches *)
  let cm w facts = match A1743.cost_matches (parse1743 w) facts with None -> "None" | Some v -> b1743 v in
  p1743 "cm any empty2" (cm {|{"any":[]}|} []);
  p1743 "cm all both true" (cm {|{"all":[{"x":{"equals":1743}},{"y":{"equals":3486}}]}|} [("x",A1743.Fact_number 1743.);("y",A1743.Fact_number 1743.)]);
  p1743 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1743}},{"y":{"equals":3486}}]}|} [("y",A1743.Fact_number 3486.)]);
  p1743 "cm not missing" (cm {|{"not":{"x":{"equals":1743}}}|} [("x",A1743.Fact_number 1743.)]);
  p1743 "cm not scalar" (cm {|{"not":"x1743"}|} []);
  p1743 "cm gt inf bound" (cm {|{"x":{"gt":1e999}}|} [("x",A1743.Fact_number 1743.)]);
  p1743 "cm equals num vs str" (cm {|{"x":{"equals":1743}}|} [("x",A1743.Fact_string "1743")]);
  p1743 "cm in nums" (cm {|{"x":{"in":[1743,3486]}}|} [("x",A1743.Fact_number 3486.)]);
  p1743 "cm lt str bound" (cm {|{"x":{"lt":1743}}|} [("x",A1743.Fact_number 1743.)]);
  p1743 "cm gte eq bound" (cm {|{"x":{"gte":3486}}|} [("x",A1743.Fact_number 1743.)]);
  p1743 "cm lte over" (cm {|{"x":{"lte":3486}}|} [("x",A1743.Fact_number 3486.)]);
  p1743 "cm unknown key cond" (cm {|{"x":{"neq":1743}}|} [("x",A1743.Fact_number 3486.)]);
  (* override/factor *)
  p1743 "override overrides null" (js1743 (A1743.cost_override (parse1743 {|{"price":1743,"overrides":null}|}) []));
  p1743 "override string item" (js1743 (A1743.cost_override (parse1743 {|{"price":1743,"overrides":["x1743"]}|}) []));
  p1743 "override no when match" (js1743 (A1743.cost_override (parse1743 {|{"price":1743,"overrides":[{"when":{"x":{"equals":1}},"price":3486},{"price":5229}]}|}) []));
  p1743 "override when missing fact" (js1743 (A1743.cost_override (parse1743 {|{"price":1743,"overrides":[{"when":{"x":{"equals":1743}},"price":3486},{"price":5229}]}|}) []));
  let cf f path = string_of_float (A1743.cost_factor_at (parse1743 f) path) in
  p1743 "cf bool leaf" (cf {|{"a":null}|} ["a"]);
  p1743 "cf deep num" (cf {|{"a":{"b":3486}}|} ["a";"b"]);
  p1743 "cf scalar mid path" (cf {|{"a":1743}|} ["a";"b"]);
  p1743 "cf numeric string" (cf {|{"a":"x1743"}|} ["a"]);
  p1743 "cf empty path obj" (cf {|1743|} []);
  p1743 "cf arr leaf" (cf {|{"a":[1743,3486]}|} ["a";"0"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1743.estimate_cost (parse1743 cost) u facts) in
  let u = A1743.empty_cost_usage in
  p1743 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 3486.; cache_read_input_tokens=Some 3486.} []);
  p1743 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 0.} []);
  p1743 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 1743.; reasoning_tokens=Some 3486.} []);
  p1743 "est websearch zero" (est {|{"webSearch":{"price":1743}}|} {u with web_searches=Some 2.} []);
  p1743 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1743}]}|}
    {u with input_tokens=Some 1743.} [("x",A1743.Fact_number 1.)]);
  p1743 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1743}}}|} {u with media=[("audio","input",[("seconds",3486.)])]} []);
  p1743 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 1743000.; input_tokens=Some 3486.} []);
  p1743 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some infinity} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1743.Fact_string s->s|A1743.Fact_number n->string_of_float n|A1743.Fact_bool x->b1743 x))
    (A1743.cost_facts ~usage:usg ~body:(parse1743 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1743 "facts tier string" (facts {|{"service_tier":"flex1743","speed":"fast1743"}|} Turn.empty_usage None);
  p1743 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1h"));
  p1743 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 3486.; cacheReadInputTokens=Some 3486.} None);
  p1743 "trim no slash" (String.escaped (A1743.trim_base_url "http://h1743/api/"));
  p1743 "trim empty" (String.escaped (A1743.trim_base_url "/"));
  p1743 "encode reserved" (A1743.encode_uri_component "a+b=c&d");
  p1743 "encode tilde bang" (A1743.encode_uri_component "!1743*()");
  p1743 "encode space pct" (A1743.encode_uri_component "x@y:z1743");
  List.iter (fun s -> p1743 ("valid2 "^s) (b1743 (A1743.valid_url s)))
    ["http://h1743:80/x"; "wss://h/x1743"; "https://h/%2"; "http://h1743-";
     "https://h/p#1743"; "http://[::1]"; "http://h:0"; "http://.h1743"];
  p1743 "query append second" (A1743.apply_query "http://h/p#frag" [("z",["1743"])]);
  p1743 "query empty val" (A1743.apply_query "http://h/p?b=0" [("b",[""])]);
  p1743 "query dup keys list" (A1743.apply_query "http://h/p?a=0" [("a",["1743";"3486"])]);
  p1743 "query multi vals2" (A1743.apply_query "http://h/p" [("a",[]);("b",["1743"])]);
  p1743 "render slash path" (match A1743.endpoint_render ~base_url:"http://h/api/" ~path:"v1743" () with Ok s->s|Error e->e);
  p1743 "render query list" (match A1743.endpoint_render ~base_url:"http://h/" ~path:"/v1743" ~query:[("a",[])] () with Ok s->s|Error e->e);
  p1743 "render no base path" (match A1743.endpoint_render ~base_url:"" ~path:"/v1743" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1743.history_message = { role; content } in
  let call id name ns pe = A1743.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1743.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1743.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1743.History_text t -> "text:"^t | A1743.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1743.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1743 r.result | A1743.History_file j -> "file:"^js1743 j) m.content)^"]") msgs) in
  let txt v = parse1743 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1743 "norm call result same msg" (show (A1743.normalize_tool_history [msg "assistant" [A1743.History_text "first1743"]; msg "assistant" [call "c1743" "f1743" None false];
    msg "tool" [res "c1743" "f1743" None false (txt "ok1743")]]));
  p1743 "norm pe call only" (show (A1743.normalize_tool_history [msg "assistant" [call "1743" "h1743" (Some "ns1743") true]; msg "tool" [res "1743" "h1743" (Some "ns1743") true (txt "ok1743")]]));
  p1743 "norm dup result" (show (A1743.normalize_tool_history [msg "assistant" [call "1743" "f" None false; call "3486" "g" None true];
    msg "tool" [res "1743" "f" None false (txt "a1743"); res "3486" "g" None true (txt "dup1743")]]));
  p1743 "norm system only" (show (A1743.normalize_tool_history [msg "system" [A1743.History_text "dev1743"]]));
  p1743 "norm file part" (show (A1743.normalize_tool_history [msg "user" [A1743.History_file (parse1743 {|{"uri":"u1743.png","mime":"image/png"}|})]]));
  p1743 "norm ns mismatch" (show (A1743.normalize_tool_history [msg "assistant" [call "1743" "f" (Some "a1743") false];
    msg "tool" [res "1743" "f" None false (txt "x1743")]]));
  p1743 "norm assistant mid" (show (A1743.normalize_tool_history [msg "assistant" [A1743.History_text "mid1743"]; msg "tool" [res "1743" "f" None false (txt "x1743")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1743.Fold_text t -> "T:"^t.text | A1743.Fold_reasoning r -> "R:"^r.text
    | A1743.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1743.Fold_tool_result r -> "Res:"^r.id
    | A1743.Fold_compaction c -> "Comp:"^c.provider) (A1743.fold_content st)) in
  let fold evs = let st = A1743.fold_empty () in List.iter (fun e -> ignore (A1743.fold_reduce st e)) evs; st in
  p1743 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1743";text="a1743";native=None};
    Turn.Reasoning_delta{id="3486";text="r1743";native=None}; Turn.Text_delta{id="1743";text="b1743";native=None}]));
  p1743 "fold complete stop" (match A1743.fold_complete (fold [Turn.Text_delta{id="1";text="yo1743";native=None};
    Turn.Text_delta{id="1";text="more1743";native=None}]) with Some _ -> "some" | None -> "none");
  p1743 "fold partial reasoning" (match A1743.partial_of_fold (fold [Turn.Reasoning_delta{id="1743";text="part1743";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1743 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1743a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1743b";name="g1743";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1743.fold_tool_call) -> c.id) (A1743.fold_tool_calls st)));
  p1743 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=None;native=None}]));
  p1743 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=None;native=None}; Turn.Text_delta{id="1";text="b1743";native=None}]));
  p1743 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=None;native=None}]));
  (* secret/auth *)
  let module Au1743 = A1743.Auth in
  p1743 "secret placeholder2" (b1743 (A1743.Secret.is_placeholder (A1743.Secret.make "placeholder1743")) ^ b1743 (A1743.Secret.is_placeholder (A1743.Secret.make ""))
    ^ A1743.Secret.to_string (A1743.Secret.make "sk-1743") ^ js1743 (A1743.Secret.to_json (A1743.Secret.make "sk-1743")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1743.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1743 "auth get header exact" (match Au1743.get_header [("X-A","1743");("x-a","3486")] "x-a" with Some v -> v | None -> "none");
  p1743 "auth set replace dup" (hdrs (Au1743.set_header [("X-A","1743");("x-a","3486")] "X-A" "5229"));
  p1743 "auth remove exact" (hdrs (Au1743.remove_header [("X-A","1743");("X-B","3486")] "x-b"));
  p1743 "auth bearer value" (apply (Au1743.bearer "tok1743") []);
  p1743 "auth header empty name" (apply (Au1743.header "X-1743" "") []);
  p1743 "auth api_key env first" (apply (Au1743.from_authentication ~env:(fun n -> if n="K2" then Some "v1743" else None) (Au1743.api_key ["K1";"K2"]) None) []);
  p1743 "auth api_key env none" (apply (Au1743.from_authentication ~env:(fun _ -> Some "env1743") (Au1743.api_key ["K1743"]) None) []);
  p1743 "auth api_key explicit none" (apply (Au1743.from_authentication ~env:(fun _ -> Some "env1743") (Au1743.api_key ["K"]) (Some (Some "tok1743"))) []);
  p1743 "auth custom error" (apply (Au1743.custom (fun hs -> Ok hs)) [("a1743","b1743")]);
  p1743 "auth and_then both ok" (apply (Au1743.and_then (Au1743.header "a" "1743") (Au1743.header "a" "3486")) []);
  p1743 "auth or_else second" (apply (Au1743.or_else (Au1743.custom (fun _ -> Error (Au1743.missing "x1743"))) (Au1743.header "c" "3486")) []);
  p1743 "auth to_ai_error named" (let (t,m) = Au1743.to_ai_error (Au1743.missing "K1743") in t^":"^m);
  p1743 "auth config env set" (apply (Au1743.credential_bearer (Au1743.config ~env:(fun _ -> Some "env1743") "K1743")) []);
  (* media *)
  p1743 "kind forms4" (String.concat "," (List.map M1743.kind_of ["image/webp";"audio/wav";"video/webm";"application/json";"text/html";"IMAGE/PNG"]));
  List.iter (fun (l,s) -> p1743 ("detect2 "^l) (match M1743.detect_media_type s with Some t -> t | None -> "none"))
    [("gif87","GIF87a");("riff wave","RIFF\x00\x00\x00\x00WAVE");("pdf1743","%PDF-2.0");
     ("jpeg sig","\xff\xd8\xff");("ogg sig","OggS")];
  List.iter (fun s -> p1743 ("ext2 "^s) (match M1743.media_type_extension s with Some t -> t | None -> "none"))
    ["image/png";"audio/wav";"video/webm";"text/plain";"image/gif"];
  p1743 "filetype upper ext" (match M1743.file_media_type "junk1743" "photo1743.PNG" with Some t -> t | None -> "none");
  p1743 "filetype dotfile" (match M1743.file_media_type "junk1743" "noext1743" with Some t -> t | None -> "none");
  let asset a = a.M1743.media_type ^ "|" ^ (match a.M1743.source with M1743.Bytes r -> "bytes:"^hex1743 r.data | M1743.Base64 r -> "b64:"^r.data | M1743.Url r -> "url:"^r.url | M1743.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1743.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1743 ("dataurl4 "^s) (tryasset (fun () -> M1743.from_data_url s)))
    ["data:image/gif;base64,R0lG"; "data:video/mp4;base64,AAAA";
     "data:image/png;base64,QQ=="; "data:;base64,QQ=="];
  p1743 "parse data url b64" (match M1743.parse_data_url "data:image/gif;base64,R0lG" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1743 ("isb64d "^String.escaped s) (b1743 (M1743.is_base64 s)))
    ["QQ"; "QUE"; "QUJDRA=="; "QQ== "; "-_8="];
  List.iter (fun s -> p1743 ("decodeheadd "^String.escaped s) (hex1743 (M1743.base64_decode_head s)))
    ["/w=="; "//8="; "QUJDRA"; ""];
  p1743 "b64 encode3" (String.concat "," (List.map M1743.base64_encode [""; "a"; "ab"; "\x00\x01"; "3486"]));
  p1743 "make string url" (tryasset (fun () -> M1743.make (M1743.String_input "https://h/x1743.jpg")));
  p1743 "make bytes png" (tryasset (fun () -> M1743.make (M1743.Bytes_input "GIF89a1743")));
  p1743 "image data url" (tryasset (fun () -> M1743.image (M1743.String_input "https://h/x1743.mp4")));
  p1743 "inline bytes2" (match M1743.inline (M1743.bytes ~media_type:"image/png" "\x89PNG") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1743 "inline url" (match M1743.inline (M1743.url ~media_type:"video/mp4" "https://h/i1743.mp4") with Some _ -> "some" | None -> "none");
  p1743 "is_image forms2" (String.concat "," (List.map (fun mt -> b1743 (M1743.is_image_asset (M1743.url ~media_type:mt "http://h")))
    ["image/webp";"audio/mpeg";"image/svg+xml";"application/pdf"]));
  p1743 "source b64 json" (js1743 (M1743.source_to_json (M1743.Base64 {data="QQ==";media_type="image/gif"})));
  p1743 "source ref json" (js1743 (M1743.source_to_json (M1743.Ref {provider="openai";id="f1743";media_type=Some "image/png"})));
  p1743 "source of json ref" (match M1743.source_of_json (parse1743 {|{"type":"url","url":"https://h/z1743.png"}|}) with Some s -> js1743 (M1743.source_to_json s) | None -> "none");
  p1743 "asset json plain" (js1743 (M1743.asset_to_json (M1743.bytes ~media_type:"image/gif" "GIF89a")));
  p1743 "local https ok" (match M1743.local_file_rejection (M1743.url "file:///tmp/x1743.png") with Some m -> m | None -> "none");
  p1743 "expires set" (fo1743 (M1743.expires_at (M1743.url ~expires_at:1743. "https://h/x")));
  p1743 "from tool file https" (asset (M1743.from_tool_file ~uri:"https://h/t1743.mp3" ~mime:"audio/mpeg"));
  (* cache *)
  let expl e = match e with C1743.No_explicit -> "none" | C1743.Explicit_all -> "all" | C1743.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1743 ("gateway4 "^s) (expl (C1743.gateway_cache s)))
    ["anthropic/claude-1743"; "azure/gpt-1743"; "vertex/gemini-1743"; "cohere/x1743"; "xai/x1743"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1743.r_tools r.C1743.r_system
    (match r.C1743.r_messages with None -> "none" | Some C1743.Latest_user_message -> "user" | Some C1743.Latest_assistant -> "asst" | Some (C1743.Tail n) -> "tail"^string_of_int n) in
  p1743 "resolve object tail" (resolved (C1743.resolve (Some (C1743.Object {tools=Some true;system=Some true;messages=Some (Some (C1743.Tail 0));ttl=Some "1h"}))));
  p1743 "resolve object none-msg" (resolved (C1743.resolve (Some (C1743.Object {tools=Some true;system=Some true;messages=Some (Some C1743.Latest_assistant);ttl=Some "24h"}))));
  p1743 "resolve absent" (resolved (C1743.resolve None));
  p1743 "select no-explicit auto" (resolved (C1743.select_policy C1743.No_explicit None));
  p1743 "select targets auto2" (resolved (C1743.select_policy (C1743.Explicit_targets {targets=["system"];max_breakpoints=Some 1}) None));
  let part kind cache : C1743.part = { kind; cache } in
  let hint ttl : C1743.hint = { ttl } in
  let req tools system messages cache explicit : C1743.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1743:C1743.part) = p1743.kind^(match p1743.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1743.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1743.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1743.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1743.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1743.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1743.messages)^"]" in
  let msgc role kinds : C1743.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1743 "cache auto tools sys" (showreq (C1743.apply (req [C1743.Tool{name="b1743";cache=None};C1743.Namespace{name="ns1743";tools=[C1743.Tool{name="a1743";cache=None}]}]
    [part "text" None] [msgc "user" ["text"]; msgc "assistant" ["text"]] (Some C1743.Auto) C1743.Explicit_all)));
  p1743 "cache manual tool hint2" (showreq (C1743.with_manual (req [C1743.Tool{name="t1743";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1743.Explicit_all)
    {C1743.tool_hints=[];system_hints=[(0,hint (Some "1h"))];message_hints=[((0,1),hint None)]}));
  p1743 "cache manual mixed oob" (showreq (C1743.with_manual (req [] [] [] None C1743.Explicit_all)
    {C1743.tool_hints=[(-1,hint None)];system_hints=[(1743,hint None)];message_hints=[((0,1743),hint None)]}));
  p1743 "breakpoints cap0" (let bp = C1743.new_breakpoints ~cap:0 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1743.max_breakpoints);
  p1743 "cache control hint5m" (let bp = C1743.new_breakpoints () in
    match C1743.cache_control bp (Some (hint (Some "5m"))) with Some j -> mjs1743 j | None -> "none");
  p1743 "cache control drain" (let bp = C1743.new_breakpoints ~cap:2 () in
    let first = C1743.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1743.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1743 "places none policy" (b1743 (C1743.places_markers (req [] [] [] None C1743.No_explicit)));
  p1743 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1743 v) (C1743.openai_ttl_fields C1743.Explicit_all (Some (C1743.Object {tools=None;system=None;messages=None;ttl=Some "1h"})))));
  p1743 "manual of applied2" (let r = C1743.apply (req [C1743.Tool{name="t1743";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1743.Auto) C1743.Explicit_all) in
    let m = C1743.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1743 "partial to json2" (js1743 (A1743.partial_to_json {A1743.text=""}));
  p1743 "partial of json text" (match A1743.partial_of_json (parse1743 {|{"text":"hi1743"}|}) with Some x -> x.text | None -> "none");
  p1743 "partial of json scalar" (match A1743.partial_of_json (parse1743 {|{"text":1743}|}) with Some x -> x.text | None -> "none");
  p1743 "with partial set" (let e = {A1743.reason_tag="Y1743";message="m1743";partial=None} in
    match (A1743.with_partial e (Some {A1743.text=""})).partial with Some x -> x.text | None -> "none");
  p1743 "with partial keep" (let e = {A1743.reason_tag="Y1743";message="m1743";partial=Some {A1743.text=""}} in
    match (A1743.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1743 = A1743.Extraction in
  p1743 "ext consts2" (E1743.provider ^ "|" ^ E1743.route_name ^ "|" ^ string_of_int (List.length E1743.answer_types));
  p1743 "ext endpoint plain" (E1743.endpoint_path "/a/b1743/" ^ "|" ^ E1743.endpoint_path "");
  p1743 "ext body plain" (js1743 (E1743.body ~model_id:"m1743" ~input:"" ~fields:[] ()));
  p1743 "ext validate bogus" (match E1743.validate_fields [("f1743", parse1743 {|{"type":"bogus1743"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1743 "ext is answer3" (String.concat "," (List.map (fun t -> b1743 (E1743.is_answer_type t)) ["boolean";"estimate";"bogus1743";""]));
  let dec t s = match E1743.decode_answer t (parse1743 s) with Ok j -> js1743 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1743 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":1743}|}); ("number",{|{"value":"1743"}|});
     ("date",{|{"value":1743}|}); ("list",{|{"value":"x1743"}|});
     ("estimate",{|{}|}); ("boolean",{|{"value":"true"}|})];
  let resp fields env = match E1743.decode_response ~fields (parse1743 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1743 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1743 u.inputTokens^"/"^fo1743 u.outputTokens^"/"^fo1743 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1743 "ext resp two fields" (resp [("f",parse1743 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1743"}}}}|});
  p1743 "ext resp extra answer" (resp [("f",parse1743 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":1743}}}}|});
  p1743 "ext resp empty env" (resp [("f",parse1743 {|{"type":"text"}|})] {|{"result":{}}|});
  (* compaction *)
  let module Cp1743 = A1743.Compaction in
  p1743 "comp part full" (match Cp1743.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1743");("encrypted",Message.String "enc1743")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1743 "comp part summary only2" (match Cp1743.part_of_json (Message.Object [("type",Message.String "text");("provider",Message.String "p1743")]) with
    Some c -> c.provider | None -> "none");
  p1743 "comp part null" (match Cp1743.part_of_json (Message.Array []) with
    Some _ -> "some" | None -> "none");
  p1743 "comp resp with usage" (match Cp1743.response_of_json (Message.Object [("replacement",Message.Array []);("usage",Message.Null)]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1743 (u <> None) | None -> "none");
  p1743 "comp resp scalar" (match Cp1743.response_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1743 "comp can forms2" (String.concat "," (List.map (fun m -> b1743 (Cp1743.can_compact ?mechanism:m Cp1743.no_compact_api))
    [Some "endpoint"; Some "trigger1743"; Some ""]));
  p1743 "comp unsupported trigger2" (match Cp1743.unsupported_compaction ~provider:"p1743" ~route:"r1743" ~mechanism:"endpoint1743" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1743 "comp unsupported endpoint2" (match Cp1743.unsupported_compaction ~provider:"p1743" ~route:"r1743" ~mechanism:"" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1743 = A1743.Request_encoding in
  p1743 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1743.of_string s with Some e -> Re1743.to_string e | None -> "none")
    ["GZIP";"Zstd";"br";"identity"]));
  p1743 "enc threshold2" (string_of_int (Re1743.fast_gzip_threshold / 1743));
  p1743 "enc headers gzip" (let (hs, body) = Re1743.headers ~encoding:Re1743.Zstd "hi1743" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1743 "enc compress small" (match Re1743.compress "x1743" (Some Re1743.Gzip) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1743 "enc compress none enc" (match Re1743.compress "x1743" (Some Re1743.None_encoding) with Some _ -> "some" | None -> "none");
  p1743 "enc decompress plain" (match Re1743.decompress Re1743.Gzip "not-gzip1743" with Some s -> s | None -> "none");
  (* route *)
  let module R1743 = A1743.Route_adapter in
  let proto : (Json.t, string, int) R1743.protocol = { id="p1743";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1743.http ~name:"n1743" ~kind:"k1743" ~protocol:proto ~path:"v1743" in
  let model = { R1743.id="m1743"; provider="prov1743"; api } in
  let reqh = R1743.request ~model:{model with api=R1743.with_base_url api "http://h/base1743/"} ~prompt:"hi1743" in
  p1743 "route compile slash" (match R1743.compile reqh with Ok pr -> pr.url ^ " " ^ js1743 pr.body | Error e -> e.message);
  p1743 "route terminal ok" (match R1743.require_terminal ~route:"r1743"
      [Turn.Text_delta{id="1";text="hi1743";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1743 "route terminal no finish" (match R1743.require_terminal ~route:"r1743"
      [Turn.Text_delta{id="1";text="hi1743";native=None}; Turn.Text_delta{id="2";text="more1743";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1743 "route stream empty" (match R1743.stream ~send:(fun ~url:_ ~body:_ -> "") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1743 "route generate finish2" (match R1743.generate ~send:(fun ~url:_ ~body:_ -> "a1743\nb1743\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1743 = List.rev !collected1743 in
   let slice1743 a1743 b1743 =
     List.filteri (fun i1743 _ -> i1743 >= a1743 && i1743 < b1743) all1743
   in
   check "D1743 1 token sub sum"
     (slice1743 0 8 =
      [
        "1743.";
        "0.";
        "nan";
        "1742.5";
        "0.";
        "-inf";
        "None";
        "3487." ])
   ;
   check "D1743 2 visible tool-result"
     (slice1743 8 16 =
      [
        "0.";
        "0.";
        "0.";
        "5229.";
        "{\"type\":\"error\",\"value\":\"e1743\"}";
        "{\"type\":\"json\",\"value\":[1743]}";
        "{\"type\":\"text\",\"value\":false}";
        "{\"type\":\"JSON\",\"value\":{}}" ])
   ;
   check "D1743 3 is-value sanitize"
     (slice1743 16 24 =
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
   check "D1743 4 sanitize json allow repair"
     (slice1743 24 32 =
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
   check "D1743 5 repair parse-partial"
     (slice1743 32 40 =
      [
        "780d0a7931373433";
        "0b1b";
        "e29da4";
        "\"a1743\239\191\189\"";
        "{\"k1743\239\191\189\":\"v1743\"}";
        "{\"a\":[{\"b1743\":[{\"c1743\":\"\239\191\1891743\"}]}]}";
        "511 496 0 -1744 0 12 0 13";
        "{\\\"i\\\":1743,}" ])
   ;
   check "D1743 6 parse-partial shapes"
     (slice1743 40 48 =
      [
        "{'j':3486}";
        "\\\"\\\\udc00\\\\ud800\\\"";
        "\\\"\\\\u1743\\\"";
        "\\\"a\\\\u0008b\\\"";
        "[true,false,]";
        "Malformed:invalid number at position 0";
        "[1743]";
        "{}" ])
   ;
   check "D1743 7 parse-partial allow merge"
     (slice1743 48 56 =
      [
        "\"x1743\"";
        "[]";
        "null";
        "true";
        "false";
        "[]";
        "Malformed:invalid number at position 0";
        "1743" ])
   ;
   check "D1743 8 merge cost-matches"
     (slice1743 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"t1743\"";
        "[1743]";
        "{}";
        "[1743e999]";
        "[1743]";
        "true";
        "null" ])
   ;
   check "D1743 9 cost-matches ops"
     (slice1743 64 72 =
      [
        "{\"a\":1743}";
        "\"s1743\"";
        "-Infinity";
        "Infinity";
        "true";
        "{\"a\":1743}";
        "{\"a\":{\"b\":3486}}";
        "{\"a\":1743}" ])
   ;
   check "D1743 10 override factor"
     (slice1743 72 80 =
      [
        "{\"a\":1743}";
        "{\"a\":1743}";
        "{\"a\":{\"b\":1743,\"c\":5229}}";
        "{\"when\":{\"x\":1743},\"a\":3486}";
        "{\"a\":1743}";
        "false";
        "false";
        "None" ])
   ;
   check "D1743 11 factor estimate"
     (slice1743 80 88 =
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
   check "D1743 12 estimate facts trim encode"
     (slice1743 88 96 =
      [
        "false";
        "{\"price\":1743,\"overrides\":null}";
        "{\"price\":1743,\"overrides\":[\"x1743\"]}";
        "{\"price\":1743,\"overrides\":[{\"when\":{\"x\":{\"equals\":1}},\"price\":3486},{\"price\":5229}]}";
        "{\"price\":1743,\"overrides\":[{\"when\":{\"x\":{\"equals\":1743}},\"price\":3486},{\"price\":5229}]}";
        "1.";
        "3486.";
        "1743." ])
   ;
   check "D1743 13 encode valid-url"
     (slice1743 96 104 =
      [
        "1.";
        "1743.";
        "1.";
        "0.";
        "0.";
        "3486.";
        "3.486";
        "3486." ])
   ;
   check "D1743 14 valid-url query endpoint"
     (slice1743 104 112 =
      [
        "6076098.";
        "1743.";
        "inf";
        "serviceTier=flex1743,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=3486.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1743/api";
        "" ])
   ;
   check "D1743 15 endpoint normalize"
     (slice1743 112 120 =
      [
        "a%2Bb%3Dc%26d";
        "!1743*()";
        "x%40y%3Az1743";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1743 16 normalize fold"
     (slice1743 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p#frag?z=1743";
        "http://h/p?b=";
        "http://h/p?a=1743&a=3486";
        "http://h/p?b=1743";
        "http://h/apiv1743" ])
   ;
   check "D1743 17 fold secret auth"
     (slice1743 128 136 =
      [
        "http://h/v1743?";
        "InvalidRequest: Invalid request URL: /v1743";
        "assistant:[text:first1743] | assistant:[call:c1743/f1743] | tool:[res:c1743/f1743={\"type\":\"text\",\"value\":\"ok1743\"}]";
        "assistant:[call:1743/h1743] | tool:[res:1743/h1743={\"type\":\"text\",\"value\":\"ok1743\"}]";
        "assistant:[call:1743/f,call:3486/g] | tool:[res:1743/f={\"type\":\"text\",\"value\":\"a1743\"},res:3486/g={\"type\":\"text\",\"value\":\"dup1743\"}]";
        "system:[text:dev1743]";
        "user:[file:{\"uri\":\"u1743.png\",\"mime\":\"image/png\"}]";
        "assistant:[call:1743/f] | tool:[res:1743/f={\"type\":\"text\",\"value\":\"x1743\"}]" ])
   ;
   check "D1743 18 auth headers api-key"
     (slice1743 136 144 =
      [
        "assistant:[text:mid1743] | tool:[res:1743/f={\"type\":\"text\",\"value\":\"x1743\"}]";
        "T:a1743b1743,R:r1743";
        "none";
        "None";
        "t1743a,t1743b";
        "";
        "T:ab1743";
        "R:r" ])
   ;
   check "D1743 19 auth custom media kind"
     (slice1743 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1743";
        "x-a=5229";
        "X-A=1743";
        "Ok authorization=Bearer tok1743";
        "Err value:Missing auth credential: value";
        "Ok authorization=Bearer v1743";
        "Ok authorization=Bearer env1743" ])
   ;
   check "D1743 20 media detect extension"
     (slice1743 152 160 =
      [
        "Ok authorization=Bearer tok1743";
        "Ok a1743=b1743";
        "Ok a=3486";
        "Ok c=3486";
        "Authentication:Missing auth credential: K1743";
        "Ok authorization=Bearer env1743";
        "image,audio,video,other,document,image";
        "image/gif" ])
   ;
   check "D1743 21 media data-url base64"
     (slice1743 160 168 =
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
   check "D1743 22 base64 make inline"
     (slice1743 168 176 =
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
   check "D1743 23 inline source asset"
     (slice1743 176 184 =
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
   check "D1743 24 asset gateway resolve"
     (slice1743 184 192 =
      [
        "";
        ",YQ==,YWI=,AAE=,MzQ4Ng==";
        "application/octet-stream|url:https://h/x1743.jpg";
        "image/gif|bytes:47494638396131373433";
        "application/octet-stream|url:https://h/x1743.mp4";
        "image/png|iVBORw==|data:image/png;base64,iVBORw==";
        "none";
        "true,false,true,false" ])
   ;
   check "D1743 25 resolve select cache"
     (slice1743 192 200 =
      [
        "{\"type\":\"base64\",\"data\":\"QQ==\",\"mediaType\":\"image/gif\"}";
        "{\"type\":\"ref\",\"provider\":\"openai\",\"id\":\"f1743\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/z1743.png\"}";
        "{\"source\":{\"type\":\"bytes\",\"data\":\"R0lGODlh\",\"mediaType\":\"image/gif\"}}";
        "local files cannot be sent by reference; read them with ai.file(path)";
        "1743.";
        "audio/mpeg|url:https://h/t1743.mp3";
        "all" ])
   ;
   check "D1743 26 cache manual breakpoints"
     (slice1743 200 208 =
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
   check "D1743 27 breakpoints places partial"
     (slice1743 208 216 =
      [
        "false true none";
        "tools[b1743,ns1743(1)] sys[text*] msgs[user:text,assistant:text*]";
        "tools[t1743] sys[text*] msgs[user:text+text*]";
        "tools[] sys[] msgs[]";
        "0 0 4";
        "{\"type\":\"ephemeral\",\"ttl\":\"5m\"}";
        "none/none";
        "false" ])
   ;
   check "D1743 28 partial extraction"
     (slice1743 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"\"}";
        "hi1743";
        "none";
        "";
        "";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1743 29 extraction decode response"
     (slice1743 224 232 =
      [
        "//a/b1743/|/";
        "{\"model\":\"m1743\",\"state\":\"\",\"fields\":{}}";
        "ok";
        "false,true,false,false";
        "Error";
        "Error";
        "Error";
        "Error" ])
   ;
   check "D1743 30 compaction encoding"
     (slice1743 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1743\"} usage=none";
        "Err InvalidOutput:Cloudflare Run returned an invalid answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1743/-";
        "none";
        "none" ])
   ;
   check "D1743 31 encoding route"
     (slice1743 240 248 =
      [
        "0/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: endpoint1743";
        "Unknown compaction mechanism: ";
        "none,none,none,none";
        "1203";
        "content-type=application/json,content-encoding=zstd|19" ])
   ;
   check "D1743 32 route terminal stream"
     (slice1743 248 256 =
      [
        "25";
        "none";
        "none";
        "http://h/base1743/v1743 {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "Provider:The provider response ended unexpectedly.";
        "ok parts=1" ]))
  ;
  (* D1744 Provider_openai four-hundred-eleventh
     deep boundary remainder: rotation D1741
     Provider_openai four-hundred-tenth/D1742
     Provider_gemini four-hundred-tenth/D1743
     Ai_core four-hundred-eleventh, this
     Provider_openai four-hundred-eleventh, next
     D1745 Provider_gemini four-hundred-eleventh;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1741-D1743 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004 lines with
     four hundred and ten prior faces still has
     a full remainder (159/256 values differ
     from D1741 after rotation normalization,
     generic-numeric 137/256), so no fallback.
     Pins flipped spellings/shapes vs D1741 with
     1744/3488 values (gen1744 flips 255/255
     gen576 pairs reverse b->a, same base
     direction as D1738, opposite D1741;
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
     see gen1744.py):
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
     (per-label detail in body1744.inc /
     labels1744.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module P1744 = Provider_openai in
  let js1744 = P1744.json_to_string in
  let obj1744 f1744 = Message.Object f1744 in
  let str1744 s1744 = Message.String s1744 in
  let so1744 = function None -> "None" | Some s1744 -> "Some " ^ s1744 in
  let fo1744 = function
    | None -> "None" | Some f1744 -> "Some " ^ string_of_float f1744 in
  let io1744 = function
    | None -> "None" | Some i1744 -> "Some " ^ string_of_int i1744 in
  let b1744 = string_of_bool in
  let req1744 ?(provider1744 = "openai") ?(base_url1744 = "")
      ?(model1744 = "m1744") msgs1744 =
    { (P1744.default_request ~provider:provider1744 ~model:model1744 msgs1744)
      with P1744.base_url = base_url1744 } in
  let err1744 (e1744 : P1744.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1744.problem e1744.message (io1744 e1744.status) (so1744 e1744.code)
      (so1744 e1744.body)
      (match e1744.http with
       | None -> "None"
       | Some h1744 ->
           h1744.Provider_error.url ^ "/" ^ string_of_int h1744.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1744, v1744) -> k1744 ^ "=" ^ v1744) h1744.headers))
      (io1744 e1744.retry_after_ms) (so1744 e1744.cause) in
  let usage1744 = function
    | None -> "None"
    | Some (u1744 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1744 u1744.inputTokens) (fo1744 u1744.outputTokens)
          (fo1744 u1744.nonCachedInputTokens) (fo1744 u1744.cacheReadInputTokens)
          (fo1744 u1744.cacheWriteInputTokens) (fo1744 u1744.reasoningTokens)
          (fo1744 u1744.totalTokens) (fo1744 u1744.cost_usd)
          (match u1744.cost_source with None -> "-" | Some s1744 -> s1744) in
  let ev1744 = function
    | Turn.Text_start t1744 -> "Text_start " ^ t1744.id
    | Turn.Text_delta t1744 -> "Text_delta " ^ t1744.id ^ " " ^ t1744.text
    | Turn.Text_end t1744 -> "Text_end " ^ t1744.id
    | Turn.Reasoning_start t1744 -> "Reasoning_start " ^ t1744.id
    | Turn.Reasoning_delta t1744 ->
        "Reasoning_delta " ^ t1744.id ^ " " ^ t1744.text
    | Turn.Reasoning_end t1744 -> "Reasoning_end " ^ t1744.id
    | Turn.Tool_input_start t1744 -> "Tool_input_start " ^ t1744.id ^ " " ^ t1744.name
    | Turn.Tool_input_delta t1744 ->
        "Tool_input_delta " ^ t1744.id ^ " " ^ t1744.name ^ " " ^ t1744.text
    | Turn.Tool_input_end t1744 -> "Tool_input_end " ^ t1744.id ^ " " ^ t1744.name
    | Turn.Tool_input_error t1744 ->
        "Tool_input_error " ^ t1744.id ^ " " ^ t1744.name ^ " raw=" ^ t1744.raw
    | Turn.Tool_call t1744 ->
        "Tool_call " ^ t1744.id ^ " " ^ t1744.name ^ " " ^ js1744 t1744.input
        ^ " pe=" ^ (match t1744.providerExecuted with
                    | None -> "-" | Some x1744 -> b1744 x1744)
        ^ " nat=" ^ (match t1744.native with
                     | None -> "-" | Some ns1744 -> js1744 (obj1744 ns1744))
    | Turn.Finish t1744 ->
        "Finish " ^ Turn.finish_reason_to_string t1744.finish.Turn.reason
        ^ " raw=" ^ Option.value t1744.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1744 t1744.usage
    | Turn.Raw r1744 -> "Raw " ^ js1744 r1744
    | _ -> "Other" in
  let evs1744 = function
    | Ok es1744 ->
        "Ok[" ^ string_of_int (List.length es1744) ^ "] "
        ^ String.concat " | " (List.map ev1744 es1744)
    | Error e1744 -> "Error " ^ err1744 e1744 in
  let seq1744 ?(require1744 = true) ?(raw1744 = false) payloads1744 =
    let parser1744 =
      P1744.create_parser ~require_finish_reason:require1744
        ~include_raw:raw1744 () in
    let steps1744 =
      List.map (fun p1744 -> evs1744 (P1744.step parser1744 p1744)) payloads1744 in
    String.concat " ;; " steps1744
    ^ " ;; finish: " ^ evs1744 (P1744.finish_events parser1744) in
  let sse1744 ?(require1744 = true) ?(raw1744 = false) body1744 =
    evs1744
      (P1744.parse_sse ~require_finish_reason:require1744 ~include_raw:raw1744
         body1744) in
  let expl1744 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1744 ->
        "targets[" ^ String.concat "," t1744.targets ^ "]cap="
        ^ io1744 t1744.max_breakpoints in
  let asset1744 source1744 mt1744 : Ai_core.Media.asset =
    { source = source1744; media_type = mt1744 } in
  let bytes1744 mt1744 data1744 =
    asset1744 (Ai_core.Media.Bytes { data = data1744; media_type = mt1744 }) mt1744 in
  let b64_1744 mt1744 data1744 =
    asset1744 (Ai_core.Media.Base64 { data = data1744; media_type = mt1744 }) mt1744 in
  let url1744 mt1744 u1744 =
    asset1744
      (Ai_core.Media.Url { url = u1744; media_type = Some mt1744; expires_at = None })
      mt1744 in
  let ref1744 mt1744 =
    asset1744
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1744 })
      mt1744 in
  let try1744 f1744 = try js1744 (f1744 ()) with Failure m1744 -> "Failure:" ^ m1744 in
  let text1744 t1744 = Ai_core.Content_part.Text t1744 in
  let med1744 ?filename1744 a1744 =
    Ai_core.Content_part.Media { asset = a1744; filename = filename1744; native = None } in
  let marker1744 = Some (obj1744 [ ("type", str1744 "ephemeral") ]) in
  let asst1744 ?(text1744 = "") ?reasoning1744 ?(parts1744 = []) ?(calls1744 = []) () =
    P1744.Assistant
      { text = text1744; reasoning = reasoning1744; reasoning_parts = parts1744;
        tool_calls = calls1744 } in
  let call1744 id1744 name1744 input1744 : P1744.tool_call =
    { id = id1744; name = name1744; input = input1744; native = None } in
  let tool1744 name1744 =
    P1744.make_tool ~name:name1744 ~description:"d" ~input_schema:(obj1744 []) () in
  let body1744 r1744 = try1744 (fun () -> P1744.body r1744) in
  let schema1744 =
    obj1744
      [ ("type", str1744 "object");
        ("properties", obj1744 [ ("input", obj1744 [ ("type", str1744 "string") ]) ]);
        ("required", Message.Array [ str1744 "input" ]) ] in
  let ff1744 name1744 =
    P1744.make_tool ~name:name1744 ~description:"d" ~input_schema:schema1744
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1744 r1744 = expl1744 (P1744.explicit_of_request r1744) in
  let fr1744 r1744 =
    match P1744.map_finish_reason r1744 with
    | Ok f1744 -> Turn.finish_reason_to_string f1744
    | Error e1744 -> "Error:" ^ e1744.problem ^ ":" ^ e1744.message in
   let collected1744 = ref [] in
   let p1744 _label1744 value1744 = collected1744 := value1744 :: !collected1744 in
  (
  p1744 "consts rev" (P1744.adapter ^ "|" ^ P1744.path ^ "|" ^ P1744.default_base_url);
  p1744 "body empty model slash" (body1744 (req1744 ~model1744:"1744~Model?1744&z=3488" []));
  p1744 "js float 0" (js1744 (Message.Float (1744.875)));
  p1744 "js float 1" (js1744 (Message.Float (-1744.1744)));
  p1744 "js float 2" (js1744 (Message.Float (-17.44e12)));
  p1744 "js float 3" (js1744 (Message.Float (3.488e13)));
  p1744 "js float 4" (js1744 (Message.Float (3488.1744)));
  p1744 "js float 5" (js1744 (Message.Float (3e-323)));
  p1744 "js float 6" (js1744 (Message.Float (-17.44e-308)));
  p1744 "js float 7" (js1744 (Message.Float (1.7976931348623157e308)));
  p1744 "mj '00'" (js1744 (P1744.message_of_json (Json.Number "001744")));
  p1744 "mj '-00'" (js1744 (P1744.message_of_json (Json.Number "-1744.5")));
  p1744 "mj '+2'" (js1744 (P1744.message_of_json (Json.Number "1744e-3")));
  p1744 "mj '007'" (js1744 (P1744.message_of_json (Json.Number "1744__1744")));
  p1744 "mj '2.'" (js1744 (P1744.message_of_json (Json.Number ".1744e2")));
  p1744 "mj '.25'" (js1744 (P1744.message_of_json (Json.Number "+.1744")));
  p1744 "mj '2e'" (js1744 (P1744.message_of_json (Json.Number "1744E")));
  p1744 "mj '2e-'" (js1744 (P1744.message_of_json (Json.Number "1744E-")));
  p1744 "mj '0x1f'" (js1744 (P1744.message_of_json (Json.Number "0o17")));
  p1744 "mj '2_000'" (js1744 (P1744.message_of_json (Json.Number "_1744")));
  p1744 "jom 0.2" (Json.to_string (P1744.json_of_message (Message.Float (-0.))));
  p1744 "jom 2e6" (Json.to_string (P1744.json_of_message (Message.Float (17.44e6))));
  p1744 "jom 2e7" (Json.to_string (P1744.json_of_message (Message.Float (-17.44e7))));
  p1744 "jom -2e-7" (Json.to_string (P1744.json_of_message (Message.Float (3.141592653589793))));
  p1744 "jom 5.49174413488174423" (Json.to_string (P1744.json_of_message (Message.Float (-. nan))));
  p1744 "jom nan" (Json.to_string (P1744.json_of_message (Message.Float (infinity))));
  p1744 "jom infinity" (Json.to_string (P1744.json_of_message (Message.Float (17441744.1744))));
  p1744 "jom neg_infinity" (Json.to_string (P1744.json_of_message (Message.Float (174417441744174417441744.))));
  p1744 "field shape" (js1744 (obj1744 (P1744.opt_field "zz1744" (Some (Message.Array [])) [("yy1744", Message.Bool true)])));
  p1744 "field shape" (io1744 (P1744.int_field "mm1744" (obj1744 [("mm1744", str1744 "1744")])));
  p1744 "native header" ((match P1744.native_header (Some [("a", obj1744 [("header", Message.Bool true)])]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "native header" ((match P1744.native_header (Some [("a", Message.Int 1744)]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "native header" ((match P1744.native_header (Some [("a", obj1744 [("header", Message.Float 17.44)]); ("b", obj1744 [("header", Message.Array [str1744 "h1744"])])]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "native header" ((match P1744.native_header (Some [("a", obj1744 [("HEADER", str1744 "cap1744")])]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "native header" ((match P1744.native_header (Some [("a", obj1744 [("header", obj1744 [("y1744", Message.Int 3488)])])]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "native header" ((match P1744.native_header (Some [("k1744", obj1744 [("header", obj1744 [("header", str1744 "3488")])])]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "native header" ((match P1744.native_header (Some [("a", obj1744 [("header", str1744 "first1744"); ("header", str1744 "second1744")])]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "native header" ((match P1744.native_header (Some [("header", str1744 "bare1744")]) with None -> "None" | Some j1744 -> Json.to_string j1744));
  p1744 "audio audio/aac1744" (P1744.audio_format "audio/wav1744");
  p1744 "audio audio/x-aac1744" (P1744.audio_format "audio/x-wav1744");
  p1744 "audio audio/xx-aac1744" (P1744.audio_format "audio/vnd.wav1744");
  p1744 "audio audio/X-AAC1744" (P1744.audio_format "Audio/Wav1744");
  p1744 "audio aac" (P1744.audio_format "wav");
  p1744 "audio x-flac" (P1744.audio_format "x-wav");
  p1744 "audio audio/vnd.wave;codecs=1744" (P1744.audio_format "audio/webm;codecs=1744");
  p1744 "audio audio/" (P1744.audio_format "audio/1744");
  p1744 "audio /" (P1744.audio_format "/1744");
  p1744 "audio " (P1744.audio_format "");
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (bytes1744 "image/avif1744" "zz1744") None));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (b64_1744 "image/tiff1744" "SUkq") (Some "x1744.tiff")));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (url1744 "video/mkv1744" "http://v1744") None));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (bytes1744 "video/avi1744" "zz1744") None));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (ref1744 "audio/wav1744") None));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (ref1744 "image/png1744") (Some "n1744.png")));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (bytes1744 "text/md1744" "#1744") None));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (url1744 "audio/wav" "http://j1744") None));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (bytes1744 "audio/flac1744" "zz1744") (Some "a1744.flac")));
  p1744 "media" (try1744 (fun () -> P1744.lower_media_part (b64_1744 "audio/aac1744" "RklG") None));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content None [text1744 "c1744"; text1744 "d1744"; text1744 "e1744"]));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content marker1744 [med1744 (bytes1744 "image/png" "zz"); text1744 "m1744"]));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content None [med1744 (url1744 "image/jpeg" "http://j"); med1744 (url1744 "image/png" "http://i")]));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content marker1744 [med1744 (url1744 "image/gif" "http://g")]));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content None [text1744 " "]));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content None [med1744 (url1744 "image/png" "http://i"); med1744 (url1744 "image/gif" "http://g"); text1744 "after1744"]));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content marker1744 [text1744 "y1744"; text1744 "z1744"]));
  p1744 "luc" (try1744 (fun () -> P1744.lower_user_content (Some (obj1744 [("type", str1744 "ephemeral"); ("ttl", Message.Int 1744)])) [text1744 "b1744"]));
  p1744 "wrap lower" (P1744.wrap_system_update "&amp;1744;");
  p1744 "wrap lower" (P1744.wrap_system_update "'1744' & \"x\"");
  p1744 "wrap lower" (P1744.wrap_system_update "&lt;1744&gt;");
  p1744 "wrap lower" (try1744 (fun () -> P1744.lower_message (P1744.System "\n1744")));
  p1744 "wrap lower" (try1744 (fun () -> P1744.lower_message (P1744.User "  u1744  ")));
  p1744 "wrap lower" (try1744 (fun () -> P1744.lower_message (P1744.System_update "\t")));
  p1744 "wrap lower" (try1744 (fun () -> P1744.lower_message ~groq:true (P1744.System_update "")));
  p1744 "wrap lower" (try1744 (fun () -> P1744.lower_message (P1744.User_content [text1744 ""])));
  p1744 "wrap lower" (try1744 (fun () -> P1744.lower_message (P1744.User_content [text1744 "h1744"])));
  p1744 "wrap lower" (try1744 (fun () -> P1744.lower_message ~custom:(P1744.custom_tools [ff1744 "g1744"] ["text"]) (P1744.User "u1744")));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message (asst1744 ~reasoning1744:"r1744" ~text1744:"" ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message (asst1744 ~text1744:"" ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message ~groq:true (asst1744 ~text1744:"t1744" ~reasoning1744:"r1744" ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message (asst1744 ~calls1744:[call1744 "1744" "f1744" (Message.Array [])] ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message (asst1744 ~text1744:"t" ~calls1744:[call1744 "1" "f" (str1744 "raw1744")] ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message (asst1744 ~calls1744:[call1744 "1" "f" (Message.Bool true); call1744 "22" "g" (Message.Float (-17.44))] ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message ~custom:(P1744.custom_tools [ff1744 "f1744"] ["text"]) (asst1744 ~calls1744:[call1744 "1" "f" (obj1744 [("input", str1744 "")])] ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message ~custom:(P1744.custom_tools [ff1744 "f1744"] ["text"]) (asst1744 ~calls1744:[call1744 "1" "f" (obj1744 [("input", Message.Int 1744)])] ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message ~custom:(P1744.custom_tools [ff1744 "f1744"] ["text"]) (asst1744 ~calls1744:[call1744 "1" "g" (obj1744 [("input", Message.Array [])])] ())));
  p1744 "assistant" (try1744 (fun () -> P1744.lower_message (asst1744 ~parts1744:[("q1744", Some [("openai", obj1744 [("k1744", str1744 "v1744")])]); ("p1744", None)] ~text1744:"t1744" ())));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Tool_result {id="y1744"; content="s1744"})));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Tool_result {id=""; content=""})));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Tool_result_content {id="1"; content=[text1744 "cap1744 head"; med1744 (url1744 "image/png" "http://i")]})));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Tool_result_content {id="1"; content=[text1744 "only1744"; text1744 "more1744"]})));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Assistant_content [text1744 ""])));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Assistant_content [med1744 (url1744 "image/png" "http://i"); text1744 "a1744"])));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Assistant_compaction {provider="r1744"; id=Some "i1744"; encrypted=None; text=Some "t1744"})));
  p1744 "toolcontent" (try1744 (fun () -> P1744.lower_message (P1744.Effort_update (Some "high1744"))));
  p1744 "cached" (try1744 (fun () -> P1744.lower_message_cached None (P1744.System "s1744")));
  p1744 "cached" (try1744 (fun () -> P1744.lower_message_cached marker1744 (P1744.User_content [text1744 "c1744"])));
  p1744 "cached" (try1744 (fun () -> P1744.lower_message_cached None (P1744.User "u1744")));
  p1744 "cached" (try1744 (fun () -> P1744.lower_message_cached marker1744 (P1744.User_content [text1744 "b1744"; text1744 "a1744"])));
  p1744 "cached" (try1744 (fun () -> P1744.lower_message_cached None (asst1744 ~text1744:"t1744" ~reasoning1744:"r1744" ())));
  p1744 "cached" (try1744 (fun () -> P1744.lower_message_cached None (P1744.Tool_result {id="1"; content="r1744"})));
  p1744 "cached" (js1744 (Message.Array (P1744.lower_messages_cached None (P1744.User "u1744"))));
  p1744 "cached" (js1744 (Message.Array (P1744.lower_messages_cached marker1744 (P1744.Tool_result_content {id="1"; content=[text1744 "a1744"; text1744 "b1744"]}))));
  p1744 "cached" (js1744 (Message.Array (P1744.lower_messages_cached marker1744 (P1744.User_content [med1744 (url1744 "image/png" "http://i")]))));
  p1744 "cached" (try1744 (fun () -> P1744.lower_message_cached None (P1744.System_update "x1744")));
  p1744 "has tool" (b1744 (P1744.has_tool_history [P1744.User "u1744"; P1744.Tool_result {id="1"; content="r1744"}]));
  p1744 "has tool" (b1744 (P1744.has_tool_history [asst1744 ~text1744:"t1744" ()]));
  p1744 "has tool" (b1744 (P1744.has_tool_history [P1744.System "s1744"]));
  p1744 "has tool" (b1744 (P1744.has_tool_history [P1744.Assistant_content [text1744 "a1744"]]));
  p1744 "has tool" (b1744 (P1744.has_tool_history [asst1744 ~reasoning1744:"r1744" ()]));
  p1744 "has tool" (b1744 (P1744.has_tool_history [P1744.Tool_result_content {id="1"; content=[text1744 "r1744"]}; P1744.User "u1744"]));
  p1744 "contains" (b1744 (P1744.contains_sub "17445" "05"));
  p1744 "contains" (b1744 (P1744.contains_sub "abc1744" "c5"));
  p1744 "contains" (b1744 (P1744.contains_sub "1744" ""));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"groq-1744" ~base_url1744:"" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"groq1744" ~base_url1744:"" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"groq1744" ~base_url1744:"" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"openrouter-1744" ~base_url1744:"" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"openrouter1744" ~base_url1744:"" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"openrouter1744" ~base_url1744:"" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"together-1744" ~base_url1744:"" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"together1744" ~base_url1744:"" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"together1744" ~base_url1744:"" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"fireworks-1744" ~base_url1744:"" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"fireworks1744" ~base_url1744:"" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"fireworks1744" ~base_url1744:"" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"cerebras-1744" ~base_url1744:"" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"cerebras1744" ~base_url1744:"" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"cerebras1744" ~base_url1744:"" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"xai-1744" ~base_url1744:"" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"xai1744" ~base_url1744:"" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"xai1744" ~base_url1744:"" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"perplexity-1744" ~base_url1744:"" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"perplexity1744" ~base_url1744:"" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"perplexity1744" ~base_url1744:"" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"x" ~base_url1744:"https://api.deepseek.com/v1" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"x" ~base_url1744:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"x" ~base_url1744:"https://api.deepseek.com/v1" [])));
  p1744 "detect" (P1744.max_tokens_field (req1744 ~provider1744:"x" ~base_url1744:"https://api.moonshot.ai/v1" []) ^ "/" ^ b1744 (P1744.supports_store (req1744 ~provider1744:"x" ~base_url1744:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1744 (P1744.supports_strict_mode (req1744 ~provider1744:"x" ~base_url1744:"https://api.z.ai/api/paas/v4" [])));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"openai" ~base_url1744:"" ~model1744:"gpt-1744-mini" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"digitalocean" ~base_url1744:"" ~model1744:"claude-1744" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"openrouter" ~base_url1744:"" ~model1744:"anthropic/claude-1744-sonnet" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"openrouter" ~base_url1744:"" ~model1744:"openai/gpt-1744" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"alibaba" ~base_url1744:"" ~model1744:"qwen3-1744" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"alibaba" ~base_url1744:"" ~model1744:"qwq-1744-max" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"alibaba" ~base_url1744:"" ~model1744:"glm-1744-air" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"x" ~base_url1744:"https://openrouter.ai/api/v1" ~model1744:"google/gemini-1744-pro" []));
  p1744 "explicit" (show_expl1744 (req1744 ~provider1744:"x" ~base_url1744:"https://inference.do-ai.run/v1" ~model1744:"m1744" []));
  p1744 "split" ((let (s1744,o1744,r1744)=P1744.split_system [P1744.System "a1744"; P1744.System "b1744"] in String.concat "+" s1744 ^ "@" ^ string_of_int o1744 ^ "/" ^ string_of_int (List.length r1744)));
  p1744 "split" ((let (s1744,o1744,r1744)=P1744.split_system [P1744.User "u"; P1744.System "a1744"; P1744.System_update "x1744"] in String.concat "+" s1744 ^ "@" ^ string_of_int o1744 ^ "/" ^ string_of_int (List.length r1744)));
  p1744 "split" ((let (s1744,o1744,r1744)=P1744.split_system [P1744.System_update "x1744"; P1744.User "u"] in String.concat "+" s1744 ^ "@" ^ string_of_int o1744 ^ "/" ^ string_of_int (List.length r1744)));
  p1744 "split" ((let (s1744,o1744,r1744)=P1744.split_system [P1744.System "d1744"; P1744.User "u"; P1744.System ""] in String.concat "+" s1744 ^ "@" ^ string_of_int o1744 ^ "/" ^ string_of_int (List.length r1744)));
  p1744 "abstract" ((let a1744=P1744.abstract_message (P1744.System_update "s1744") in a1744.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1744 -> pt1744.Ai_core.Cache_policy.kind) a1744.content)));
  p1744 "abstract" ((let a1744=P1744.abstract_message (P1744.User_content [text1744 "u1744"]) in a1744.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1744 -> pt1744.Ai_core.Cache_policy.kind) a1744.content)));
  p1744 "abstract" ((let a1744=P1744.abstract_message (P1744.Tool_result_content {id="1"; content=[text1744 "r1744"]}) in a1744.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1744 -> pt1744.Ai_core.Cache_policy.kind) a1744.content)));
  p1744 "abstract" ((let a1744=P1744.abstract_message (asst1744 ~text1744:"a1744" ()) in a1744.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1744 -> pt1744.Ai_core.Cache_policy.kind) a1744.content)));
  p1744 "abstract" ((let a1744=P1744.abstract_message (P1744.Effort_update (Some "low1744")) in a1744.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1744 -> pt1744.Ai_core.Cache_policy.kind) a1744.content)));
  p1744 "cache" ((let (mm1744,tm1744)=P1744.cache_markers (req1744 [P1744.System "s1744"; P1744.User "u1744"]) in string_of_int (List.length mm1744) ^ "/" ^ string_of_int (List.length tm1744)));
  p1744 "cache" ((let (mm1744,tm1744)=P1744.cache_markers { (req1744 ~provider1744:"openrouter" [P1744.User "u"; P1744.System "s"]) with P1744.tools=[tool1744 "f1744"; tool1744 "g1744"] } in String.concat "," (List.map (fun (i1744,m1744)->string_of_int i1744 ^ "=" ^ (match m1744 with None->"-"|Some v1744->js1744 v1744)) mm1744) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1744->js1744 v1744) tm1744)));
  p1744 "cache" ((let p1744=P1744.cache_placement { (req1744 ~provider1744:"digitalocean" [P1744.User "u"]) with P1744.tools=[tool1744 "f1744"] } in string_of_int (List.length p1744.system_hints) ^ "/" ^ string_of_int (List.length p1744.message_hints) ^ "/" ^ string_of_int (List.length p1744.tool_hints)));
  p1744 "cache" (body1744 { (req1744 ~provider1744:"openrouter" [P1744.User "u"]) with P1744.tools=[tool1744 "f1744"; tool1744 "g1744"] });
  p1744 "cache" (body1744 { (req1744 [P1744.System "s"; P1744.User "u"]) with P1744.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some false });
  p1744 "cache" (body1744 { (req1744 [P1744.System "s"; P1744.User "u"]) with P1744.cache=None; cache_marker_writer=Some true });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.max_tokens=Some 0 });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.temperature=Some 3.488 });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.top_p=Some 3.488; frequency_penalty=Some (-1.744); presence_penalty=Some 1.744 });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.seed=Some (-1744); stop=Some ["b1744"; "c1744"] });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.reasoning_effort=Some "high1744" });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.store=Some false });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.parallel_tool_calls=Some true });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.metadata=Some []; safety_identifier=None; prompt_cache_key=None; service_tier=Some "flex1744"; verbosity=Some "high1744" });
  p1744 "body opts" (body1744 { (req1744 [P1744.User "u"]) with P1744.stream_usage=false });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[] });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[tool1744 "g1744"; tool1744 "f1744"]; tool_choice=Some P1744.Required });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[tool1744 "g1744"]; tool_choice=Some P1744.Auto });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[tool1744 "f1744"; tool1744 "g1744"]; tool_choice=Some P1744.None_choice });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[tool1744 "f1744"]; tool_choice=Some (P1744.Function "f1744") });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tool_choice=Some P1744.Required });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tool_choice=Some (P1744.Function "z1744") });
  p1744 "body tools" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[P1744.make_tool ~name:"n1744" ~description:"d1744" ~input_schema:(obj1744 []) ()] });
  p1744 "body tools" (body1744 { (req1744 ~provider1744:"groq" [P1744.User "u"]) with P1744.groq=false; tools=[tool1744 "f1744"] });
  p1744 "body msgs" (body1744 (req1744 [P1744.User "u1744"; asst1744 ~text1744:"a1744" (); P1744.System "s1744"]));
  p1744 "body msgs" (body1744 (req1744 [P1744.System_update "x1744"; P1744.User "u"]));
  p1744 "body msgs" (body1744 (req1744 [P1744.System_update "x1744"; P1744.System "s1744"; P1744.User "u"]));
  p1744 "body msgs" (body1744 (req1744 [P1744.System "s1744"; P1744.System ""; P1744.User "u"]));
  p1744 "body msgs" (body1744 { (req1744 [P1744.User "u"]) with P1744.groq=true; reasoning_format=Some "parsed1744"; include_reasoning=Some true; user=None });
  p1744 "body msgs" (body1744 { (req1744 ~model1744:"gpt-oss-1744" [P1744.User "u"]) with P1744.groq=true });
  p1744 "body msgs" (body1744 { (req1744 [asst1744 ~reasoning1744:"r1744" ()]) with P1744.groq=true });
  p1744 "body msgs" (body1744 (req1744 [P1744.User "u1744"; P1744.Tool_result {id="1"; content="r1744"}]));
  p1744 "classify" (err1744 (P1744.classify ~message:"" ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"m1744" ~status:0 ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"rate_limit1744" ~status:429 ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"quota1744" ~status:403 ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"m" ~status:1744 ~code:"invalid_api_key1744" ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"m" ~status:1744 ~code:"model_not_found1744" ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"m" ~status:1744 ~retry_after_ms:0 ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"m" ~status:1744 ~headers:[("Retry-After","1744")] ~url:"https://api.openai.com/v1744" ()));
  p1744 "classify" (err1744 (P1744.classify ~message:"context_length1744" ~status:400 ()));
  p1744 "http ci" (err1744 (P1744.with_http (P1744.classify ~message:"m1744" ()) ~url:"https://c1744/x" ~status:0 ~headers:[]));
  p1744 "http ci" (err1744 (P1744.with_http (P1744.classify ~message:"m1744b" ~status:1744 ()) ~url:"https://d1744" ~status:1744 ~headers:[("Z1744","w")]));
  p1744 "http ci" (b1744 (P1744.contains_ci "World1744" "WOR"));
  p1744 "http ci" (b1744 (P1744.contains_ci "World1744" "1744x"));
  p1744 "http ci" (b1744 (P1744.contains_ci "a" "A"));
  p1744 "http ci" (b1744 (P1744.contains_ci "" ""));
  p1744 "finish stop" (fr1744 "Stop");
  p1744 "finish length" (fr1744 "LENGTH");
  p1744 "finish tool_calls" (fr1744 "tool_calls1744");
  p1744 "finish content_filter" (fr1744 "content_filter1744");
  p1744 "finish function_call" (fr1744 "function_call1744");
  p1744 "finish eos" (fr1744 "eos");
  p1744 "finish end_turn" (fr1744 "end_turn1744");
  p1744 "finish max_tokens" (fr1744 "max_tokens1744");
  p1744 "finish refusal" (fr1744 "refusal1744");
  p1744 "usage" (fo1744 (P1744.sum_tokens [Some 17.44; Some 1744.]));
  p1744 "usage" (fo1744 (P1744.sum_tokens [Some 1744.; Some (-1744.)]));
  p1744 "usage" (usage1744 (P1744.map_usage (Some (obj1744 [("prompt_tokens",Message.Int 0)]))));
  p1744 "usage" (usage1744 (P1744.map_usage None));
  p1744 "usage" (usage1744 (P1744.map_usage (Some (obj1744 [("prompt_tokens",Message.Int 3488);("completion_tokens",Message.Int 1744);("total_tokens",Message.Int 1744)]))));
  p1744 "usage" (usage1744 (P1744.map_usage (Some (obj1744 [("prompt_tokens",Message.Int 1744);("prompt_tokens_details",obj1744 [("cached_tokens",Message.Int 3488)])]))));
  p1744 "usage" (usage1744 (P1744.map_usage (Some (obj1744 [("completion_tokens",Message.Int 1744);("completion_tokens_details",obj1744 [("reasoning_tokens",Message.Int 0)])]))));
  p1744 "usage" (usage1744 (P1744.map_usage (Some (obj1744 [("prompt_tokens",str1744 "1744");("completion_tokens",Message.Float 1744.9)]))));
  p1744 "usage" (usage1744 (P1744.map_usage (Some (obj1744 [("cost",Message.Float (-1.744))]))));
  p1744 "reasoning" ((match P1744.reasoning_delta (obj1744 [("reasoning_content",str1744 "")]) with None->"None"|Some (k1744,t1744)->k1744^"="^t1744));
  p1744 "reasoning" ((match P1744.reasoning_delta (obj1744 [("reasoning_text",str1744 "r1744")]) with None->"None"|Some (k1744,t1744)->k1744^"="^t1744));
  p1744 "reasoning" ((match P1744.reasoning_delta (obj1744 [("reasoning",str1744 "r1744");("reasoning_text",str1744 "r1744b")]) with None->"None"|Some (k1744,t1744)->k1744^"="^t1744));
  p1744 "reasoning" ((match P1744.reasoning_delta (obj1744 [("reasoning",Message.Int 1744)]) with None->"None"|Some (k1744,t1744)->k1744^"="^t1744));
  p1744 "reasoning" (so1744 (P1744.reasoning_detail_text (obj1744 [("reasoning_details",Message.Array [obj1744 [("type",str1744 "reasoning.summary");("summary",str1744 "S1744")]])]) ~hide_summary:false));
  p1744 "reasoning" (so1744 (P1744.reasoning_detail_text (obj1744 [("reasoning_details",Message.Array [obj1744 [("type",str1744 "reasoning.text");("text",str1744 "T1744")]])]) ~hide_summary:true));
  p1744 "reasoning" (so1744 (P1744.reasoning_detail_text (obj1744 [("reasoning_details",Message.Array [])]) ~hide_summary:false));
  p1744 "reasoning" (so1744 (P1744.reasoning_detail_text (obj1744 [("reasoning_details",Message.Array [obj1744 [("type",str1744 "reasoning.encrypted1744")]])]) ~hide_summary:false));
  p1744 "step" (seq1744 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1744\",\"function\":{\"name\":\"f1744\",\"arguments\":\"{\\\"x\\\":1744}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1744 "step" (seq1744 ["{\"choices\":[{\"delta\":{\"content\":\"\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1744 "step" (seq1744 ["{\"choices\":[{\"delta\":{\"refusal\":\"\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1744 "step" (seq1744 ["{\"error\":{\"message\":\"boom1744\",\"code\":1744}}"]);
  p1744 "step" (seq1744 ["1744garbage"; "{\"choices\":[{\"delta\":{\"content\":\"a1744\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1744 "step" (seq1744 ["{\"choices\":[{\"delta\":{\"content\":true},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1744 "step" (seq1744 ["{\"choices\":[]}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1744 "step" (seq1744 ["{\"choices\":[{\"delta\":\"x1744\",\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1744 "step" (seq1744 ["{\"choices\":[{\"delta\":{\"reasoning_content\":\"r1744\",\"content\":\"a1744\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1744 "step usage" (seq1744 ["{\"usage\":{\"completion_tokens\":1744,\"completion_tokens_details\":{\"reasoning_tokens\":1744}}}"; "[DONE]"]);
  p1744 "step usage" (seq1744 ["{\"choices\":[{\"delta\":{\"content\":\"a1744\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":1744}}"; "[DONE]"]);
  p1744 "step usage" (seq1744 ~raw1744:false ["{\"choices\":[{\"delta\":{\"content\":\"a1744\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1744 "step usage" (seq1744 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1744\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1744 "step usage" (seq1744 ["{\"choices\":[{\"delta\":{\"content\":\"x1744\"},\"finish_reason\":\"stop1744\"}]}"; "[DONE]"]);
  p1744 "step usage" (seq1744 ["{\"choices\":[{\"delta\":{\"content\":\"a1744\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":1.744}}"; "[DONE]"]);
  p1744 "step tools" (seq1744 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":2,\"id\":\"d1744\",\"function\":{\"name\":\"g1744\",\"arguments\":\"{\\\"y\\\":1744}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1744 "step tools" (seq1744 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1744\",\"function\":{\"name\":\"f1744\",\"arguments\":\"[1744\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1744\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1744 "step tools" (seq1744 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1744\",\"function\":{\"name\":\"f1744\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1744\",\"function\":{\"name\":\"f1744\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1744 "step tools" (seq1744 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1744\",\"function\":{\"name\":\"\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1744 "step tools" (seq1744 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":\"f1744\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1744 "step tools" (seq1744 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1744\",\"function\":{\"name\":\"f1744\",\"arguments\":\"[1744\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1744 "sse" (sse1744 "id:1744\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1744\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1744 "sse" (sse1744 "retry:1744\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1744\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1744 "sse" (sse1744 "data:[DONE]\n\n");
  p1744 "sse" (sse1744 "\n\n");
  p1744 "sse" (sse1744 ~require1744:true "data: {\"choices\":[{\"delta\":{\"content\":\"a1744\"},\"finish_reason\":\"length\"}]}\n\n");
  p1744 "sse" (sse1744 "event:error1744\ndata: {\"error\":{\"message\":\"boom1744\"}}\n\n");
  p1744 "sse" (sse1744 "data: {\"choices\":[{\"delta\":{\"content\":\"a1744\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n");
  p1744 "sse" (sse1744 "data: {\"choices\":[{\"delta\":{\"content\":\"a1744\"}}]}\r\n\r\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1744 "custom" (String.concat "," (List.map fst (P1744.custom_tools [ff1744 "f1744"] ["grammar1744"; "text"])));
  p1744 "custom" (String.concat "," (List.map fst (P1744.custom_tools [ff1744 "g1744"] ["text"; "grammar1744"])));
  p1744 "custom" (String.concat "," (List.map fst (P1744.custom_tools [] ["text"])));
  p1744 "custom" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[ff1744 "f1744"]; freeform_formats=["text"; "grammar1744"] });
  p1744 "custom" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[ff1744 "f1744"; tool1744 "g1744"]; freeform_formats=["grammar1744"] });
  p1744 "custom" (body1744 { (req1744 [P1744.User "u"; asst1744 ~calls1744:[call1744 "c1" "f1744" (obj1744 [("input",str1744 "bye1744")])] ()]) with P1744.tools=[ff1744 "f1744"]; freeform_formats=["text"] });
  p1744 "tail" (body1744 (req1744 ~provider1744:"openrouter" ~base_url1744:"https://example.org" ~model1744:"m1744" [P1744.User "u"]));
  p1744 "tail" (js1744 (Message.Array [Message.Object [("a1744", Message.Int 3488)]; str1744 "y1744"]));
  p1744 "tail" (seq1744 ["{\"choices\":[{\"delta\":{\"content\":\"a1744\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late3488\"}}"]);
  p1744 "tail" (usage1744 (P1744.map_usage (Some (obj1744 [("cost",Message.Float 17.44);("completion_tokens",Message.Int 1744)]))));
  p1744 "tail" (fr1744 "stop1744");
  p1744 "tail" (P1744.audio_format "audio/ogg;codecs=opus");
  p1744 "tail" (try1744 (fun () -> P1744.lower_message (P1744.User_content [text1744 "cap1744"; med1744 (url1744 "image/png" "http://i")])));
  p1744 "tail" (body1744 { (req1744 [P1744.User "u"]) with P1744.tools=[tool1744 "f1744"]; parallel_tool_calls=Some true; tool_choice=Some P1744.Auto })
   );
   let all1744 = List.rev !collected1744 in
   let slice1744 a1744 b1744 =
     List.filteri (fun i1744 _ -> i1744 >= a1744 && i1744 < b1744) all1744
   in
   check "D1744 1 consts rev"
     (slice1744 0 8 =
      [
        "openai-chat|/chat/completions|https://api.openai.com/v1";
        "{\"model\":\"1744~Model?1744&z=3488\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1744.88";
        "-1744.17";
        "-17440000000000.0";
        "34880000000000.0";
        "3488.17";
        "2.96439e-323" ])
   ;
   check "D1744 2 js float 6"
     (slice1744 8 16 =
      [
        "-1.744e-307";
        "179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123348274797826204144723168738177180919299881250404026184124858368.0";
        "1744";
        "-1744.5";
        "1.744";
        "17441744";
        "17.44";
        "0.1744" ])
   ;
   check "D1744 3 mj '2e'"
     (slice1744 16 24 =
      [
        "0.0";
        "0.0";
        "15";
        "1744.0";
        "-0";
        "1.744e+07";
        "-1.744e+08";
        "3.14159" ])
   ;
   check "D1744 4 jom 5.49174413488174423"
     (slice1744 24 32 =
      [
        "-nan";
        "inf";
        "1.74417e+07";
        "1.74417e+23";
        "{\"yy1744\":true,\"zz1744\":[]}";
        "None";
        "None";
        "None" ])
   ;
   check "D1744 5 native header"
     (slice1744 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "\"first1744\"";
        "None";
        "wav1744";
        "wav1744" ])
   ;
   check "D1744 6 audio audio/xx-aac1744"
     (slice1744 40 48 =
      [
        "vnd.wav1744";
        "Wav1744";
        "wav";
        "wav";
        "webm;codecs=1744";
        "1744";
        "1744";
        "" ])
   ;
   check "D1744 7 media"
     (slice1744 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/avif1744;base64,enoxNzQ0\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/tiff1744;base64,SUkq\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1744\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/avi1744;base64,enoxNzQ0\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/md1744";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1744 8 media"
     (slice1744 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxNzQ0\",\"format\":\"flac1744\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"RklG\",\"format\":\"aac1744\"}}";
        "\"c1744d1744e1744\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}},{\"type\":\"text\",\"text\":\"m1744\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}}]";
        "\" \"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}},{\"type\":\"text\",\"text\":\"after1744\"}]" ])
   ;
   check "D1744 9 luc"
     (slice1744 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"y1744\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"z1744\"}]";
        "[{\"type\":\"text\",\"text\":\"b1744\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":1744}}]";
        "<system-update>\010&amp;amp;1744;\010</system-update>";
        "<system-update>\010'1744' &amp; \"x\"\010</system-update>";
        "<system-update>\010&amp;lt;1744&amp;gt;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\n1744\"}";
        "{\"role\":\"user\",\"content\":\"  u1744  \"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\t\\n</system-update>\"}" ])
   ;
   check "D1744 10 wrap lower"
     (slice1744 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1744\"}";
        "{\"role\":\"user\",\"content\":\"u1744\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"r1744\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"t1744\",\"reasoning\":\"r1744\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1744\",\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"arguments\":\"[]\"}}]}" ])
   ;
   check "D1744 11 assistant"
     (slice1744 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"\\\"raw1744\\\"\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"true\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"-17.44\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":1744}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":[]}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1744\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"y1744\",\"content\":\"s1744\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"\",\"content\":\"\"}" ])
   ;
   check "D1744 12 toolcontent"
     (slice1744 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1744 head\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1744\\nmore1744\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":\"s1744\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"c1744\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1744 13 cached"
     (slice1744 96 104 =
      [
        "{\"role\":\"user\",\"content\":\"u1744\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"b1744\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"a1744\"}]}";
        "{\"role\":\"assistant\",\"content\":\"t1744\",\"reasoning_content\":\"r1744\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1744\"}";
        "[{\"role\":\"user\",\"content\":\"u1744\"}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"a1744\\nb1744\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1744\\n</system-update>\"}" ])
   ;
   check "D1744 14 has tool"
     (slice1744 104 112 =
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
   check "D1744 15 contains"
     (slice1744 112 120 =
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
   check "D1744 16 detect"
     (slice1744 120 128 =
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
   check "D1744 17 explicit"
     (slice1744 128 136 =
      [
        "none";
        "none";
        "all";
        "a1744+b1744@2/0";
        "@0/3";
        "@0/2";
        "d1744@1/2";
        "user:text" ])
   ;
   check "D1744 18 abstract"
     (slice1744 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-,-";
        "0/1/1";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1744 19 cache"
     (slice1744 144 152 =
      [
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":0,\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":3.488,\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":3.488,\"frequency_penalty\":-1.744,\"presence_penalty\":1.744,\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":-1744,\"stop\":[\"b1744\",\"c1744\"],\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"high1744\",\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1744 20 body opts"
     (slice1744 152 160 =
      [
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"verbosity\":\"high1744\",\"service_tier\":\"flex1744\",\"metadata\":{}}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":{\"type\":\"function\",\"function\":{\"name\":\"f1744\"}},\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1744 21 body tools"
     (slice1744 160 168 =
      [
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"z1744\", which is not one of the request's tools";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"n1744\",\"description\":\"d1744\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u1744\"},{\"role\":\"assistant\",\"content\":\"a1744\"},{\"role\":\"system\",\"content\":\"s1744\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1744\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1744\\n</system-update>\"},{\"role\":\"system\",\"content\":\"s1744\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"system\",\"content\":\"s1744\"},{\"role\":\"system\",\"content\":\"\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1744 22 body msgs"
     (slice1744 168 176 =
      [
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed1744\",\"include_reasoning\":true}";
        "{\"model\":\"gpt-oss-1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1744\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u1744\"},{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1744\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg= status=None code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1744 status=Some 0 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=rate_limit1744 status=Some 429 code=None body=None http=None retry=None cause=None";
        "problem=auth msg=quota1744 status=Some 403 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1744 23 classify"
     (slice1744 176 184 =
      [
        "problem=internal msg=m status=Some 1744 code=Some invalid_api_key1744 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1744 code=Some model_not_found1744 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1744 code=None body=None http=None retry=Some 0 cause=None";
        "problem=internal msg=m status=Some 1744 code=None body=None http=https://api.openai.com/v1744/1744/retry-after=1744 retry=None cause=None";
        "problem=invalid-request msg=context_length1744 status=Some 400 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1744 status=Some 0 code=None body=None http=https://c1744/x/0/ retry=None cause=None";
        "problem=internal msg=m1744b status=Some 1744 code=None body=None http=https://d1744/1744/z1744=w retry=None cause=None";
        "true" ])
   ;
   check "D1744 24 http ci"
     (slice1744 184 192 =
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
   check "D1744 25 finish eos"
     (slice1744 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1761.44";
        "Some 0.";
        "in=Some 0. out=None nonc=Some 0. cr=None cw=None rs=None tot=Some 0. cost=None src=-";
        "None" ])
   ;
   check "D1744 26 usage"
     (slice1744 200 208 =
      [
        "in=Some 3488. out=Some 1744. nonc=Some 3488. cr=None cw=None rs=None tot=Some 1744. cost=None src=-";
        "in=Some 1744. out=None nonc=Some 0. cr=Some 3488. cw=None rs=None tot=Some 1744. cost=None src=-";
        "in=None out=Some 1744. nonc=None cr=None cw=None rs=Some 0. tot=Some 1744. cost=None src=-";
        "in=None out=Some 1744.9 nonc=None cr=None cw=None rs=None tot=Some 1744.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-";
        "None";
        "reasoning_text=r1744";
        "reasoning=r1744" ])
   ;
   check "D1744 27 reasoning"
     (slice1744 208 216 =
      [
        "None";
        "Some S1744";
        "Some T1744";
        "None";
        "None";
        "Ok[2] Tool_input_start c1744 f1744 | Tool_input_delta c1744 f1744 {\"x\":1744} ;; Ok[3] Tool_input_end c1744 f1744 | Tool_call c1744 f1744 {\"x\":1744} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1744 28 step"
     (slice1744 216 224 =
      [
        "Error problem=internal msg=boom1744 status=Some 1744 code=None body=Some {\"error\":{\"message\":\"boom1744\",\"code\":1744}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1744 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1744 | Text_start text-0 | Text_delta text-0 a1744 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1744 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1744. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1744. cost=None src=-" ])
   ;
   check "D1744 29 step usage"
     (slice1744 224 232 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 a1744 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1744 ;; Ok[2] Reasoning_end reasoning-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1744 ;; Ok[2] Text_end text-0 | Finish unknown raw=stop1744 usage=None ;; finish: Ok[1] Finish unknown raw=stop1744 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1744 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.744 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.744 src=provider";
        "Ok[2] Tool_input_start d1744 g1744 | Tool_input_delta d1744 g1744 {\"y\":1744} ;; Ok[3] Tool_input_end d1744 g1744 | Tool_call d1744 g1744 {\"y\":1744} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1744 f1744 | Tool_input_delta c1744 f1744 {} | Tool_input_delta c1744 f1744 {} ;; Ok[3] Tool_input_end c1744 f1744 | Tool_input_error c1744 f1744 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1744 30 step tools"
     (slice1744 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1744 f1744 | Tool_input_delta c1744 f1744 [1744 ;; Ok[3] Tool_input_end c1744 f1744 | Tool_input_error c1744 f1744 raw=[1744 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1744 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1744 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1744 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1744 status=None code=None body=Some {\"error\":{\"message\":\"boom1744\"}} http=None retry=None cause=None" ])
   ;
   check "D1744 31 sse"
     (slice1744 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1744 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1744 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1744";
        "g1744";
        "";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1744\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"description\":\"d\",\"parameters\":{\"type\":\"object\",\"properties\":{\"input\":{\"type\":\"string\"}},\"required\":[\"input\"]},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1744\",\"input\":\"bye1744\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1744\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1744 32 tail"
     (slice1744 248 256 =
      [
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[{\"a1744\":3488},\"y1744\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1744 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late3488 status=None code=None body=Some {\"error\":{\"message\":\"late3488\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=None out=Some 1744. nonc=None cr=None cw=None rs=None tot=Some 1744. cost=Some 17.44 src=provider";
        "unknown";
        "ogg;codecs=opus";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"cap1744\"},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}";
        "{\"model\":\"m1744\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1744\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":true}" ]))
  ;
  (* D1745 Provider_gemini four-hundred-eleventh
     deep boundary remainder: rotation D1742
     Provider_gemini four-hundred-tenth/D1743
     Ai_core four-hundred-eleventh/D1744
     Provider_openai four-hundred-eleventh, this
     Provider_gemini four-hundred-eleventh, next
     D1746 Ai_core four-hundred-twelfth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1742-D1744 delivered awaiting
     muse booking, no pause.
     explore measured Provider_gemini
     1117 lines with four hundred and ten prior
     faces still has a full remainder (181/256
     values differ from D1742 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     four-hundred-eleventh is taken. Pins flipped
     spellings/shapes (1745/3490 numerics, gen1745
     flips 215/215 gen574 pairs forward a->b,
     same base as D1739 direction, opposite D1742,
     measured forward missing 0
     reverse missing 212,
     four-tier forward+single best 0 pair89
     reverse+single best 211 pair0,
     unique no-exception zero tier forward,
     no-exception tier applied,
     no exception:
     gemini-2.050/gemini-2.500 present
     x1 each in body1742, forward flip removes them
     and reintroduces gemini-2.055/gemini-2.505;
     16384/16383/65536/65537 present, forward flip
     reintroduces 32768/32767/131072/131073;
     trailing gemini-2.5.17420 in body1742,
     ren+forward-flip lands gemini-2.5.17451;
     pi/e/DBL_MAX/DBL_MIN absent and
     placeholder-protected, compound 1742.1742
     and 3484.1742 forms placeholder-guarded in ren,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/1/2/n/r/t,
     numeric-derived ren, see gen1745.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1742 spellings.
     (1745/3490 numerics pinned as-is).
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256 values).
     Residuals pinned as-is
     for muse ruling: report.md. *)
  (let module M1745 = struct
   module G1745 = Provider_gemini let js1745 = Provider_openai.json_to_string let obj1745 f1745 = Message.Object f1745
   let str1745 s1745 = Message.String s1745 let b1745 = string_of_bool
   let asset1745 source1745 media_type1745 : Ai_core.Media.asset = { source = source1745; media_type = media_type1745 }
   let url1745 url media_type1745 = asset1745 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1745 let ref1745 provider id media_type1745 =
   asset1745 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1745 let b64_1745 data media_type1745 =
   asset1745 (Ai_core.Media.Base64 { data; media_type = media_type1745 }) media_type1745
   let bytes1745 data media_type1745 = asset1745 (Ai_core.Media.Bytes { data; media_type = media_type1745 })
   media_type1745 let try1745 f1745 = try js1745 (f1745 ()) with Failure m1745 -> "Failure: " ^ m1745
   let req1745 ?(model1745 = "gemini-3-pro") msgs1745 =
   G1745.default_request ~provider:"google" ~model:model1745 msgs1745 let contents1745 ?model1745 msgs1745 =
   js1745 (Message.Array (G1745.lower_contents (req1745 ?model1745 msgs1745))) let call1745 id1745 name1745 ?signature1745
   ?(input1745 = obj1745 [ ("a", Message.Int 1) ]) () : G1745.tool_call =
   { id = id1745; name = name1745; input = input1745; signature = signature1745 }
   let asst1745 ?(text1745 = "") ?text_signature1745 ?reasoning1745 ?reasoning_signature1745 ?(tool_calls1745 = []) () =
   G1745.Assistant { text = text1745; text_signature = text_signature1745;
   reasoning = reasoning1745; reasoning_signature = reasoning_signature1745; tool_calls = tool_calls1745 }
   let mcp1745 asset1745 = Ai_core.Content_part.Media { asset = asset1745; filename = None; native = None }
   let tcp1745 t1745 = Ai_core.Content_part.Text t1745 let tool1745 name1745 : G1745.tool =
   Provider_openai.make_tool ~name:name1745 ~description:("d-" ^ name1745)
   ~input_schema:(obj1745 [ ("type", str1745 "object") ]) () let err1745 (e1745 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1745.problem e1745.message
   (match e1745.status with None -> "-" | Some i1745 -> string_of_int i1745) (Option.value e1745.code ~default:"-")
   (Option.value e1745.body ~default:"-") (Option.value e1745.cause ~default:"-") let native1745 = function
   | None -> "None" | Some l1745 -> String.concat "," (List.map (fun (k1745, v1745) -> k1745 ^ "=" ^ js1745 v1745) l1745)
   let usage1745 = function | None -> "None" | Some u1745 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1745.Turn.inputTokens with
   | None -> "-" | Some f1745 -> string_of_float f1745) (match u1745.outputTokens with
   | None -> "-" | Some f1745 -> string_of_float f1745) (match u1745.nonCachedInputTokens with
   | None -> "-" | Some f1745 -> string_of_float f1745) (match u1745.cacheReadInputTokens with
   | None -> "-" | Some f1745 -> string_of_float f1745) (match u1745.reasoningTokens with
   | None -> "-" | Some f1745 -> string_of_float f1745) (match u1745.totalTokens with
   | None -> "-" | Some f1745 -> string_of_float f1745) (match u1745.cost_usd with
   | None -> "-" | Some f1745 -> string_of_float f1745) (Option.value u1745.cost_source ~default:"-")
   let norm_id1745 id1745 = if String.length id1745 > 5 && String.sub id1745 0 5 = "tool_" then "tool_GEN" else id1745
   let ev1745 = function | Turn.Text_start t1745 -> "Text_start " ^ t1745.id | Turn.Text_delta t1745 ->
   "Text_delta " ^ t1745.id ^ " " ^ t1745.text ^ " native=" ^ native1745 t1745.native
   | Turn.Text_end t1745 -> "Text_end " ^ t1745.id ^ " native=" ^ native1745 t1745.native
   | Turn.Reasoning_start t1745 -> "Reasoning_start " ^ t1745.id | Turn.Reasoning_delta t1745 ->
   "Reasoning_delta " ^ t1745.id ^ " " ^ t1745.text ^ " native=" ^ native1745 t1745.native | Turn.Reasoning_end t1745 ->
   "Reasoning_end " ^ t1745.id ^ " native=" ^ native1745 t1745.native | Turn.Tool_call t1745 ->
   "Tool_call " ^ norm_id1745 t1745.id ^ " " ^ t1745.name ^ " " ^ js1745 t1745.input
   ^ " native=" ^ native1745 t1745.native | Turn.Finish t1745 ->
   "Finish " ^ Turn.finish_reason_to_string t1745.finish.reason
   ^ " raw=" ^ Option.value t1745.finish.raw ~default:"-" ^ " usage=" ^ usage1745 t1745.usage
   ^ " native=" ^ native1745 t1745.native | Turn.Raw r1745 -> "Raw " ^ js1745 r1745 | _ -> "Other" let evs1745 = function
   | Error e1745 -> "Error " ^ err1745 e1745 | Ok es1745 -> Printf.sprintf "Ok[%d] %s" (List.length es1745)
   (String.concat " | " (List.map ev1745 es1745))
   let step1_1745 payload1745 = evs1745 (G1745.step (G1745.create_parser ()) payload1745) let seq1745 payloads1745 =
   let parser1745 = G1745.create_parser () in
   let steps1745 = List.map (fun p1745 -> evs1745 (G1745.step parser1745 p1745)) payloads1745 in
   String.concat " ;; " steps1745 ^ " ;; finish: " ^ evs1745 (Ok (G1745.finish_events parser1745))
   let seqnr1745 items1745 = let parser1745 = G1745.create_parser () in let steps1745 = List.map (fun item1745 ->
   match item1745 with | `S s1745 -> evs1745 (G1745.step parser1745 s1745)
   | `N -> "next:" ^ evs1745 (Ok (G1745.next_request parser1745))) items1745 in String.concat " ;; " steps1745
   ^ " ;; finish: " ^ evs1745 (Ok (G1745.finish_events parser1745)) let cand1745 parts1745 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1745 let gen1745 r1745 =
   js1745 (Option.value (G1745.generation_config r1745) ~default:Message.Null)
   let body1745 r1745 = js1745 (G1745.body r1745) let contains1745 needle1745 hay1745 =
   let n1745 = String.length needle1745 and h1745 = String.length hay1745 in let rec go1745 i1745 = i1745 + n1745 <= h1745
   && (String.sub hay1745 i1745 n1745 = needle1745 || go1745 (i1745 + 1)) in go1745 0 let collected1745 = ref []
   let p1745 _label1745 value1745 = let buf1745 = Buffer.create (String.length value1745) in String.iter (function
   | '\n' -> Buffer.add_string buf1745 "\\n" | '\t' -> Buffer.add_string buf1745 "\\t"
   | '\r' -> Buffer.add_string buf1745 "\\r" | c1745 -> Buffer.add_char buf1745 c1745) value1745;
   collected1745 := Buffer.contents buf1745 :: !collected1745
   let () =
   (* A path consts (8) *)
   p1745 "path slash" (G1745.path "m1745;x"); p1745 "path paren" (G1745.path "m1745(y)");
   p1745 "path star" (G1745.path "m1745&x"); p1745 "path dquote" (G1745.path "m1745%q");
   p1745 "path models nested" (G1745.path "models//m1745");
   p1745 "consts base sentinel min" (G1745.skip_thought_signature_validator ^ "|" ^ string_of_int (G1745.min_thinking_budget + 3490)
   ^ "|" ^ G1745.default_base_url);
   p1745 "native keys order" (String.concat ";" (List.rev G1745.native_keys));
   p1745 "lower starts edges" (G1745.lower "GeMiNi1745" ^ " " ^ b1745 (G1745.starts_with "gemini-1745" "gemini")
   ^ " " ^ b1745 (G1745.starts_with "" "") ^ " " ^ b1745 (G1745.starts_with "g1745" "g1745x"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1745 ("routes " ^ m) (b1745 (G1745.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash.1745"; "gemini-2.5-pro-1745x"; "gemini-2.5-flash_1745"; "gemini-2.5;1745";
   "gemini-2.5,1745"; "gemini-2.5(1745)"; "gemini-2.5[1745]"; "gemini-2.5<1745>";
   "gemini-2.5.17451"; "gemini-2.52"; "gemini-2.505"; "gemini-2.055";
   "gemini-2.5-live-flash1745"; "gemini-live1745-2.5"; "Gemini-2.5-Pro1745"; "gemini-2.5\t1745" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1745 ("omits " ^ m) (b1745 (G1745.omits_function_call_ids m)))
   [ "gemini-7"; "gemini-16"; "gemini-17"; "gemini-22";
   "gemini-1745x"; "gemini-00004"; "gemini-live-7"; "gemini-live-15";
   "gemini-live-1745-pro"; "gemma-6"; "gemini-3490"; "gemini-1745 ";
   "gemini-3.0000"; "gemini-32-pro"; "gemini-3-pro1745"; "gemini-live-3-pro-1745" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1745 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1745.fit_thinking_budget b m)))
   [ (3490, Some 1745); (1745, Some 3490); (1745, Some 576); (1745, Some 566);
   (32768, None); (32767, None); (-1745, Some 1745); (5, Some 1745);
   (1745, Some (-3490)); (131072, Some 131072); (131073, None); (11, Some 17) ];
   (* E escape wrap text tool config (16) *)
   p1745 "escape quotes" (G1745.escape_system_update_text "\"1745\"&<>");
   p1745 "escape double amp" (G1745.escape_system_update_text "&quot;1745&quot;");
   p1745 "wrap space only" (String.escaped (G1745.wrap_system_update " \t "));
   p1745 "wrap crlf" (String.escaped (G1745.wrap_system_update "\ra1745\nb1745"));
   p1745 "text part sig empty" (js1745 (G1745.text_part ~signature:" " "v1745 "));
   p1745 "text part empty sig" (js1745 (G1745.text_part ~signature:"s1745" ""));
   p1745 "lower tool schema string" (js1745 (G1745.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Array [ str1745 "1745" ]) ())));
   p1745 "lower tool schema null" (js1745 (G1745.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Bool false) ())));
   p1745 "lower tool schema float" (js1745 (G1745.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(str1745 "1745") ())));
   p1745 "tool config required" (js1745 (G1745.lower_tool_config (G1745.Function "f1745 ")));
   p1745 "tool config none" (js1745 (G1745.lower_tool_config G1745.Auto));
   p1745 "tool config function spaces" (js1745 (G1745.lower_tool_config (G1745.Function " f1745")));
   p1745 "escape unicode lt" (G1745.escape_system_update_text "\240\159\152\128&1745");
   p1745 "wrap nested tags" (G1745.wrap_system_update "<<1745>>");
   p1745 "lower tool desc empty" (js1745 (G1745.lower_tool
   (Provider_openai.make_tool ~name:"f1745" ~description:"" ~input_schema:(obj1745 [ ("type", str1745 "string1745") ]) ())));
   p1745 "lower content part text" (js1745 (G1745.lower_content_part (tcp1745 " ")));
   (* F media part (16) *)
   p1745 "media video Gs mixed" (try1745 (fun () -> G1745.media_part (url1745 "gs://b1745/v1745.avi" "video/x-msvideo")));
   p1745 "media image https url" (try1745 (fun () -> G1745.media_part (url1745 "https://h1745/i1745.gif?x=1745" "image/gif")));
   p1745 "media pdf http url" (try1745 (fun () -> G1745.media_part (url1745 "http://h1745/a1745.wav" "audio/wav")));
   p1745 "media data uri video" (try1745 (fun () -> G1745.media_part (url1745 "data:audio/mpeg;base64,AA1745" "audio/mpeg")));
   p1745 "media ref google video" (try1745 (fun () -> G1745.media_part (ref1745 "google" "files/1745" "image/png")));
   p1745 "media bytes wav" (try1745 (fun () -> G1745.media_part (bytes1745 "\137PNG1745" "image/png")));
   p1745 "media b64 pdf" (try1745 (fun () -> G1745.media_part (b64_1745 "AA1745" "application/json")));
   p1745 "media url audio mp3" (try1745 (fun () -> G1745.media_part (url1745 "gs://b1745/a1745.mp3" "audio/mpeg")));
   p1745 "media type svg" (try1745 (fun () -> G1745.media_part (b64_1745 "AA1745" "image/bmp")));
   p1745 "media type empty" (try1745 (fun () -> G1745.media_part (b64_1745 "====" "image/png")));
   p1745 "media type slash only" (try1745 (fun () -> G1745.media_part (b64_1745 "AA1745" "/png")));
   p1745 "media bytes empty video" (try1745 (fun () -> G1745.media_part (bytes1745 "" "audio/ogg")));
   p1745 "media ref other provider" (try1745 (fun () -> G1745.media_part (ref1745 "anthropic" "file-1745" "application/pdf")));
   p1745 "media gs pdf url" (try1745 (fun () -> G1745.media_part (url1745 "gs://b1745/d1745.csv" "text/csv")));
   p1745 "media b64 webp" (try1745 (fun () -> G1745.media_part (b64_1745 "AA1745" "image/x-icon")));
   p1745 "media video gs query" (try1745 (fun () -> G1745.media_part (url1745 "gs://b1745/v1745.mp4?x=1745#y" "video/mp4")));
   (* G contents basic system (20) *)
   p1745 "contents system only" (contents1745 [ G1745.System "s1745"; G1745.System "t1745"; G1745.System "u1745" ]);
   p1745 "contents user assistant" (contents1745 [ G1745.User "u1745"; G1745.User "v1745" ]);
   p1745 "contents reasoning sig" (contents1745 [ asst1745 ~reasoning1745:"r1745" () ]);
   p1745 "contents text sig reasoning sig" (contents1745 [ asst1745 ~text1745:"t1745" ~reasoning1745:"r1745" () ]);
   p1745 "contents user content media only" (contents1745
   [ G1745.User_content [ mcp1745 (b64_1745 "AA1745" "image/png"); tcp1745 "x1745" ] ]);
   p1745 "contents assistant content text only" ((try contents1745 [ G1745.Assistant_content [ mcp1745 (b64_1745 "AA1745" "image/png") ] ] with Failure m1745 -> "Failure: " ^ m1745));
   p1745 "contents result then assistant" (contents1745
   [ G1745.Tool_result { id = "c1745"; name = "f"; content = "r1745" }; asst1745 ~text1745:"a1745" () ]);
   p1745 "contents system user system user" (contents1745
   [ G1745.System "s1745"; asst1745 ~text1745:"a1745" (); G1745.System "t1745" ]);
   p1745 "contents reasoning sig only empty" (contents1745 [ asst1745 ~text_signature1745:"ts1745" ~reasoning_signature1745:"rs1745" () ]);
   p1745 "contents empty assistant" (contents1745 [ G1745.User "" ]);
   p1745 "contents user spaces" (contents1745 [ G1745.System "" ]);
   p1745 "contents system tab merge" (contents1745 [ G1745.User "\r1745\t" ]);
   p1745 "contents two results diff" (contents1745
   [ G1745.Tool_result { id = "c1"; name = "f"; content = "r1745" };
   G1745.Tool_result { id = "c2"; name = "f"; content = "s1745" } ]);
   p1745 "contents user content empty" (contents1745 [ G1745.User_content [] ]);
   p1745 "contents assistant content empty" (contents1745 [ G1745.Assistant_content [] ]);
   p1745 "contents live3 call keep" (contents1745 ~model1745:"gemini-4-pro"
   [ asst1745 ~tool_calls1745:[ call1745 "id1745" "f" () ] () ]);
   p1745 "contents gemini2 call omit" (contents1745 ~model1745:"gemini-2-flash"
   [ asst1745 ~tool_calls1745:[ call1745 "id1745" "f" () ] () ]);
   p1745 "contents user emoji" (contents1745 [ G1745.System "\240\159\152\1281745 & \"q\"" ]);
   p1745 "contents system tags" (contents1745 [ G1745.User " 1745 " ]);
   p1745 "contents assistant text spaces" (contents1745 [ asst1745 ~reasoning1745:"\n1745\t" () ]);
   (* H calls results tool content (24) *)
   p1745 "calls four unsigned" (contents1745 [ asst1745 ~tool_calls1745:
   [ call1745 "c1" "a" ~signature1745:"s1" (); call1745 "c2" "b" ~signature1745:"s2" () ] () ]);
   p1745 "calls signed first only" (contents1745 [ asst1745 ~tool_calls1745:
   [ call1745 "c1" "a" (); call1745 "c2" "b" (); call1745 "c3" "c" ~signature1745:"s1745" () ] () ]);
   p1745 "calls signed last only" (contents1745 [ asst1745 ~tool_calls1745:
   [ call1745 "c1" "a" ~signature1745:" " (); call1745 "c2" "b" ~signature1745:"\t" () ] () ]);
   p1745 "call input string" (contents1745 [ asst1745 ~tool_calls1745:[ call1745 "c1745" "f" ~input1745:(str1745 "1745") () ] () ]);
   p1745 "call input int" (contents1745 [ asst1745 ~tool_calls1745:[ call1745 "c1745" "f" ~input1745:(Message.Int 1745) () ] () ]);
   p1745 "call input bool" (contents1745 [ asst1745 ~tool_calls1745:[ call1745 "c1745" "f" ~input1745:(Message.Bool true) () ] () ]);
   p1745 "call input nested array" (contents1745 [ asst1745 ~tool_calls1745:[ call1745 "c1745" "f"
   ~input1745:(Message.Array [ Message.Int 1745; str1745 "x1745" ]) () ] () ]);
   p1745 "result spaces content" (contents1745 [ G1745.Tool_result { id = "c1745"; name = "f"; content = " " } ]);
   p1745 "result json like" (contents1745 [ G1745.Tool_result { id = "c1745"; name = "f"; content = "{\"x\":1745}" } ]);
   p1745 "results same id diff name" (contents1745
   [ G1745.Tool_result { id = "c1745"; name = "f"; content = "r1745" };
   G1745.Tool_result { id = "c1745"; name = "g"; content = "r1745" } ]);
   p1745 "tool content media only modern" (contents1745 [ G1745.Tool_result_content { id = "c1745"; name = "f";
   content = [ mcp1745 (b64_1745 "AA1745" "image/png") ] } ]);
   p1745 "tool content legacy text only" (contents1745 ~model1745:"gemini-2.5-pro"
   [ G1745.Tool_result_content { id = "c1745"; name = "f"; content = [ tcp1745 "a1745"; mcp1745 (b64_1745 "AA1745" "image/png") ] } ]);
   p1745 "pending flush by user" ((try contents1745 [ G1745.Tool_result_content { id = "c1745"; name = "f";
   content = [ mcp1745 (url1745 "gs://b1745/v1745.mp4" "video/mp4") ] }; asst1745 ~text1745:"next1745" () ] with Failure m1745 -> "Failure: " ^ m1745));
   p1745 "pending flush by result" (contents1745 [ G1745.Tool_result_content { id = "c1745"; name = "f";
   content = [ mcp1745 (b64_1745 "AA1745" "image/png") ] };
   G1745.User "u1745" ]);
   p1745 "result omit gemini2" (contents1745 ~model1745:"gemini-2.5-flash"
   [ G1745.Tool_result { id = "c1745"; name = "f"; content = "r1745" } ]);
   p1745 "result keep gemini3" (contents1745 ~model1745:"gemini-4-pro"
   [ G1745.Tool_result { id = "c1745"; name = "f"; content = "r1745" } ]);
   p1745 "call name unicode" (contents1745 [ asst1745 ~tool_calls1745:[ call1745 "c1745" "f1745/g" () ] () ]);
   p1745 "call id spaces" (contents1745 [ asst1745 ~tool_calls1745:[ call1745 " c1745 " "f1745" () ] () ]);
   p1745 "result name empty" (contents1745 [ G1745.Tool_result { id = "c1745"; name = ""; content = "r1745" } ]);
   p1745 "tool content three texts" (contents1745 [ G1745.Tool_result_content { id = "c1745"; name = "f";
   content = [ mcp1745 (b64_1745 "AA1745" "image/png"); mcp1745 (b64_1745 "BB1745" "image/jpeg") ] } ]);
   p1745 "tool content media text media" (contents1745 [ G1745.Tool_result_content { id = "c1745"; name = "f";
   content = [ tcp1745 "pre1745"; mcp1745 (b64_1745 "AA1745" "image/png") ] } ]);
   p1745 "tool content legacy bytes text" ((try contents1745 ~model1745:"gemini-2.5-flash"
   [ G1745.Tool_result_content { id = "c1745"; name = "f"; content =
   [ tcp1745 "head1745"; mcp1745 (url1745 "gs://b1745/a1745.mp3" "audio/mpeg") ] } ] with Failure m1745 -> "Failure: " ^ m1745));
   p1745 "tool content modern ref inline" ((try contents1745 [ G1745.Tool_result_content { id = "c1745"; name = "f";
   content = [ mcp1745 (ref1745 "google" "files/1745" "image/png"); tcp1745 "cap1745" ] } ] with Failure m1745 -> "Failure: " ^ m1745));
   p1745 "calls text reasoning calls" (contents1745 [ asst1745 ~text1745:"t1745"
   ~tool_calls1745:[ call1745 "c1" "a" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1745 [ G1745.User "hi1745" ] in
   p1745 "gen temp zero" (gen1745 { req0 with temperature = Some 1.745 });
   p1745 "gen temp negative" (gen1745 { req0 with temperature = Some (-1.) });
   p1745 "gen top p one" (gen1745 { req0 with top_p = Some 1. });
   p1745 "gen top k zero" (gen1745 { req0 with top_k = Some 0 });
   p1745 "gen seed negative" (gen1745 { req0 with seed = Some (-1745) });
   p1745 "gen max zero" (gen1745 { req0 with max_tokens = Some 0 });
   p1745 "gen penalties zero" (gen1745 { req0 with frequency_penalty = Some (-1.745); presence_penalty = Some 1.745 });
   p1745 "gen stop empty list" (gen1745 { req0 with stop = Some [ ""; "" ] });
   p1745 "gen stop one empty" (gen1745 { req0 with stop = Some [ "a1745"; "a1745"; "b1745" ] });
   p1745 "gen budget zero" (gen1745 { req0 with options = { G1745.default_options with thinking_config =
   Some { G1745.thinking_budget = Some 0; include_thoughts = None; thinking_level = Some "low" } } });
   p1745 "gen budget negative" (gen1745 { req0 with options = { G1745.default_options with thinking_config =
   Some { G1745.thinking_budget = Some (-1745); include_thoughts = Some true; thinking_level = Some "medium" } } });
   p1745 "gen include false" (gen1745 { req0 with options = { G1745.default_options with thinking_config =
   Some { G1745.thinking_budget = Some 32768; include_thoughts = Some false; thinking_level = Some "minimal" } } });
   p1745 "gen level high" (gen1745 { req0 with options = { G1745.default_options with thinking_config =
   Some { G1745.thinking_budget = None; include_thoughts = None; thinking_level = Some "low1745" } } });
   p1745 "gen level High caps" (gen1745 { req0 with options = { G1745.default_options with thinking_config =
   Some { G1745.thinking_budget = None; include_thoughts = None; thinking_level = Some "LOW" } } });
   p1745 "gen level empty" (gen1745 { req0 with options = { G1745.default_options with thinking_config =
   Some { G1745.thinking_budget = None; include_thoughts = None; thinking_level = Some "" } } });
   p1745 "body cached spaces" (body1745 { req0 with options = { G1745.default_options with cached_content = Some "cachedContents/abc1745" } });
   p1745 "body tier flex" (body1745 { req0 with options = { G1745.default_options with service_tier = Some "flex1745" } });
   p1745 "body tier unknown" (body1745 { req0 with options = { G1745.default_options with service_tier = Some "priority" } });
   p1745 "body labels empty key val" (body1745 { req0 with options = { G1745.default_options with
   labels = [ ("", "v1745"); ("k1745", "") ] } });
   p1745 "body safety array" (body1745 { req0 with options = { G1745.default_options with
   safety_settings = Some (Message.Array []) } });
   p1745 "body safety null" (body1745 { req0 with options = { G1745.default_options with
   safety_settings = Some Message.Null } });
   p1745 "body safety int" (body1745 { req0 with options = { G1745.default_options with
   safety_settings = Some (Message.Int 1745) } });
   p1745 "body system one empty" (body1745 { req0 with system = [ ""; "" ] });
   p1745 "body tools two" (body1745 { req0 with tools = [ tool1745 "f1745"; tool1745 "g1745" ] });
   p1745 "body choice required no tools" (body1745 { req0 with tool_choice = Some G1745.Auto });
   p1745 "body choice auto tools" (body1745 { req0 with tools = [ tool1745 "f1745" ]; tool_choice = Some (G1745.Function "f1745") });
   p1745 "body model legacy" (body1745 (req1745 ~model1745:"gemini-2.0-flash" [ G1745.User "hi1745" ]));
   p1745 "gen all fields" (gen1745 { req0 with max_tokens = Some 3490; temperature = Some (-0.);
   top_p = Some 2.; top_k = Some (-1); seed = Some 1745; stop = Some [ "x1745" ] });
   (* J error of event (16) *)
   let eoe s = err1745 (G1745.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1745 "err code 400 plain" (eoe {|{"error":{"message":"ia1745","code":400,"status":"INVALID_ARGUMENT"}}|});
   p1745 "err code 401" (eoe {|{"error":{"message":"ua1745","code":401,"status":"UNAUTHENTICATED"}}|});
   p1745 "err code 403 plain" (eoe {|{"error":{"message":"pd1745","code":403}}|});
   p1745 "err code 429 plain" (eoe {|{"error":{"message":"rl1745","code":429}}|});
   p1745 "err code 500 plain" (eoe {|{"error":{"message":"int1745","code":500}}|});
   p1745 "err code 502" (eoe {|{"error":{"message":"bg1745","code":502}}|});
   p1745 "err code 503 no status" (eoe {|{"error":{"message":"de1745","code":504,"status":"DEADLINE_EXCEEDED"}}|});
   p1745 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1745","code":499}}|});
   p1745 "err message empty" (eoe {|{"error":{"message":"","code":400}}|});
   p1745 "err code string numeric" (eoe {|{"error":{"message":"m1745","code":"429"}}|});
   p1745 "err code float" (eoe {|{"error":{"message":"m1745","code":400.5}}|});
   p1745 "err null fields" (eoe {|{"error":[]}|});
   p1745 "err empty object" (eoe {|{"error":1745}|});
   p1745 "err details message" (eoe {|{"error":{"message":"m1745","code":400,"details":[{"x":1745}]}}|});
   p1745 "err status lowercase" (eoe {|{"error":{"message":"m1745","code":400,"status":"invalid_argument"}}|});
   p1745 "err top level string" (eoe {|"e1745"|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1745.map_finish_reason r tc) in
   p1745 "fin stop no tools" (fin (Some "STOP") false);
   p1745 "fin max tokens tools" (fin (Some "MAX_TOKENS") true);
   p1745 "fin safety no tools" (fin (Some "SAFETY") true);
   p1745 "fin recitation" (fin (Some "RECITATION") false);
   p1745 "fin blocklist" (fin (Some "BLOCKLIST") true);
   p1745 "fin prohibited content" (fin (Some "PROHIBITED_CONTENT") false);
   p1745 "fin spii" (fin (Some "SPII") false);
   p1745 "fin image prohibited" (fin (Some "IMAGE_PROHIBITED_CONTENT") false);
   p1745 "fin image other" (fin (Some "IMAGE_OTHER") true);
   p1745 "fin other" (fin (Some "OTHER") false);
   p1745 "fin unspecified no tools" (fin None false);
   p1745 "terminal stop" (match G1745.terminal_finish_reason (Some "MAX_TOKENS") with None -> "none" | Some s -> s);
   p1745 "terminal max tokens" (match G1745.terminal_finish_reason (Some "RECITATION") with None -> "none" | Some s -> s);
   p1745 "terminal other" (match G1745.terminal_finish_reason (Some "BLOCKLIST") with None -> "none" | Some s -> s);
   p1745 "terminal none" (match G1745.terminal_finish_reason None with None -> "none" | Some s -> s);
   p1745 "filtered recitation" (b1745 (G1745.content_filtered (Some "IMAGE_SAFETY")));
   p1745 "filtered blocklist" (b1745 (G1745.content_filtered (Some "SPII")));
   p1745 "filtered spii" (b1745 (G1745.content_filtered (Some "BLOCKLIST")));
   p1745 "filtered none" (b1745 (G1745.content_filtered (Some "MAX_TOKENS")));
   p1745 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1745.content_filter_reasons)
   (List.length G1745.error_finish_reasons) (List.length G1745.recoverable_finish_reasons));
   (* L usage continued (20) *)
   let mu s = usage1745 (G1745.map_usage (Stream.Json.parse_opt s)) in
   p1745 "usage prompt only" (mu {|{"promptTokenCount":3490,"candidatesTokenCount":1745}|});
   p1745 "usage candidates only" (mu {|{"candidatesTokenCount":3490,"thoughtsTokenCount":1745}|});
   p1745 "usage total only" (mu {|{"totalTokenCount":3490,"promptTokenCount":1745}|});
   p1745 "usage thoughts only" (mu {|{"promptTokenCount":1745,"cachedContentTokenCount":3490,"thoughtsTokenCount":1745}|});
   p1745 "usage cached only" (mu {|{"toolUsePromptTokenCount":1745,"thoughtsTokenCount":1745,"candidatesTokenCount":1745}|});
   p1745 "usage tooluse only" (mu {|{"promptTokenCount":-1745,"candidatesTokenCount":1745}|});
   p1745 "usage negative prompt" (mu {|{"totalTokenCount":1745.9,"promptTokenCount":3490.5}|});
   p1745 "usage float counts" (mu {|{"promptTokenCount":1745,"cost":1745}|});
   p1745 "usage cost string" (mu {|{"trafficType":"ON_DEMAND1745","promptTokenCount":1745}|});
   p1745 "usage empty object" (mu {|null|});
   p1745 "usage null json" (mu {|{"promptTokenCount":1745,"candidatesTokenCount":1745,"totalTokenCount":3490,"cachedContentTokenCount":1745,"thoughtsTokenCount":1745,"toolUsePromptTokenCount":1745,"cost":1.745}|});
   p1745 "usage extra fields" (mu {|{"candidatesTokenCount":1745,"totalTokenCount":1745}|});
   let cont ss = usage1745 (G1745.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1745 "continued empty" (cont [ {|{"candidatesTokenCount":1745,"cost":2.745}|} ]);
   p1745 "continued single" (cont [ {|{"promptTokenCount":1745,"candidatesTokenCount":5}|}; {|{"promptTokenCount":3490,"candidatesTokenCount":6}|}; {|{"promptTokenCount":1745,"candidatesTokenCount":7}|} ]);
   p1745 "continued three cost" (cont
   [ {|{"promptTokenCount":1745,"cachedContentTokenCount":100,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":50,"candidatesTokenCount":2}|} ]);
   p1745 "continued prompt last diff" (cont
   [ {|{"thoughtsTokenCount":1745,"totalTokenCount":3490}|}; {|{"thoughtsTokenCount":50,"totalTokenCount":1745}|} ]);
   p1745 "continued cached sum" (cont
   [ {|{"promptTokenCount":1745,"cost":1.745}|}; {|{"promptTokenCount":3490,"cost":0.444}|} ]);
   p1745 "continued thoughts none" (cont
   [ {|{"candidatesTokenCount":1745}|}; {|{"candidatesTokenCount":3490}|} ]);
   p1745 "sum tokens empty" (match G1745.sum_tokens [ Some 3490.; Some (-1745.) ] with None -> "none" | Some f -> string_of_float f);
   p1745 "sum tokens single neg" (match G1745.sum_tokens [ None; Some 0. ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1745 "step text finish same" (seq1745
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"text":"hi1745","thought":true}]}}]}|} ]);
   p1745 "step call finish same" (seq1745
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"pre1745"},{"functionCall":{"id":"c1745","name":"f","args":{"x":1745}}}]}}]}|} ]);
   p1745 "step reasoning only frame" (step1_1745 (cand1745 {|{"thoughtSignature":"ts1745"}|}));
   p1745 "step two calls same frame" (step1_1745 (cand1745
   {|{"functionCall":{"id":"c1","name":"f","args":{}}},{"functionCall":{"id":"c2","name":"g","args":{"y":1745}}}|}));
   p1745 "step thought sig only part" (step1_1745 (cand1745 {|{"text":"t1745","thought":true,"thoughtSignature":"sig1745"}|}));
   p1745 "step text empty no thought" (seq1745 [ cand1745 {|{"text":""}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1745 "step call args string" (step1_1745 (cand1745 {|{"functionCall":{"id":"c1745","name":"f","args":"1745"}}|}));
   p1745 "step call args int" (step1_1745 (cand1745 {|{"functionCall":{"id":"c1745","name":"f","args":[1745]}}|}));
   p1745 "step call args null" (step1_1745 (cand1745 {|{"functionCall":{"id":"c1745","name":"f","args":null}}|}));
   p1745 "step call args array" (step1_1745 (cand1745 {|{"functionCall":{"id":1745,"name":"f","args":{}}}|}));
   p1745 "step call id numeric" (step1_1745 (cand1745 {|{"functionCall":{"id":"c1745","name":1745,"args":{}}}|}));
   p1745 "step call name numeric" (step1_1745 (cand1745 {|{"functionCall":{"id":"c1745","name":"f"}}|}));
   p1745 "step executable code part" (step1_1745 (cand1745 {|{"executableCode":{"language":"PYTHON","code":"x=1745"}}|}));
   p1745 "step inline missing mime" (step1_1745 (cand1745 {|{"inlineData":{"data":"AA1745"}}|}));
   p1745 "step inline missing data" (step1_1745 (cand1745 {|{"inlineData":{"mimeType":"image/png","data":1745}}|}));
   p1745 "step file data part" (step1_1745 (cand1745 {|{"fileData":{"fileUri":"gs://b1745/v1745.mp4"}}|}));
   p1745 "step candidate index" (step1_1745
   {|{"candidates":[{"index":1,"finishReason":"SAFETY"}]}|});
   p1745 "step finish numeric" (seq1745 [ {|{"candidates":[{"finishReason":1745}]}|} ]);
   p1745 "step usage only frame" (seq1745 [ {|{"usageMetadata":"u1745"}|} ]);
   p1745 "step feedback other" (seq1745 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|} ]);
   p1745 "step error code string" (step1_1745 {|{"error":{"message":"m1745","code":503,"status":"UNAVAILABLE"}}|});
   p1745 "step candidates empty" (seq1745 [ {|{"candidates":[{}]}|} ]);
   p1745 "step candidates null" (seq1745 [ {|{"candidates":[1745]}|} ]);
   p1745 "step top array" (step1_1745 {|[]|});
   p1745 "step top number" (step1_1745 {|1745|});
   p1745 "step role MODEL caps" (step1_1745 {|{"candidates":[{"content":{"role":"model","parts":[{"text":"hi1745"}]}}]}|});
   p1745 "step text thought false" (step1_1745 (cand1745 {|{"text":"hi1745","thought":"true"}|}));
   p1745 "step text thought string" (step1_1745 (cand1745 {|{"text":"hi1745"},{"functionCall":{"id":"c1745","name":"f","args":{}},"thoughtSignature":"cs1745"}|}));
   (* N seq finish next sse (16) *)
   p1745 "seq text then error" (seq1745 [ cand1745 {|{"text":"hi1745","thought":true}|};
   {|{"candidates":[{"finishReason":"RECITATION"}]}|} ]);
   p1745 "seq call finish max" (seq1745 [ cand1745 {|{"functionCall":{"id":"c1745","name":"f","args":{}}}|};
   {|{"error":{"message":"m1745","code":500}}|} ]);
   p1745 "seq next before any" (seqnr1745 [ `N; `S {|{"text":"hi1745"}|}; `N ]);
   p1745 "seq next after finish" (seqnr1745 [ `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N; `S {|{"text":"late1745"}|} ]);
   p1745 "sse crlf" (evs1745 (G1745.parse_sse ("data: " ^ cand1745 {|{"text":"hi1745"}|} ^ "\r\n\r\n")));
   p1745 "sse multiline data" (evs1745 (G1745.parse_sse ("event: message1745\ndata: " ^ cand1745 {|{"text":"hi1745"}|} ^ "\n\n")));
   p1745 "sse done marker" (evs1745 (G1745.parse_sse "data: [DONE] \n\n"));
   p1745 "sse empty body" (evs1745 (G1745.parse_sse ": only1745\n\n"));
   p1745 "sse include raw error" (evs1745 (G1745.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1745\",\"code\":503}}\n\n"));
   p1745 "seq two finishes" (seq1745 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1745 "seq feedback then finish" (seq1745 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1745 "seq usage twice finish" (seq1745
   [ {|{"usageMetadata":{"promptTokenCount":1745,"candidatesTokenCount":1}}|};
   {|{"usageMetadata":{"promptTokenCount":3490,"candidatesTokenCount":2},"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1745 "sse custom route valid" (evs1745 (G1745.parse_sse ~route:"vertex/generate1745"
   ("data: " ^ cand1745 {|{"text":"hi1745"}|} ^ "\n\n")));
   p1745 "sse custom metadata key" (evs1745 (G1745.parse_sse ~metadata_key:"vertex1745"
   ("data: " ^ cand1745 {|{"text":"hi1745"}|} ^ "\n\n")));
   p1745 "seq reasoning call sig" (seq1745 [ cand1745 {|{"text":"r1745","thought":true,"thoughtSignature":"rs1745"}|};
   cand1745 {|{"functionCall":{"id":"c1745","name":"f","args":{}},"thoughtSignature":"cs1745"}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1745 "finish events empty parser" (evs1745 (Ok (G1745.finish_events (G1745.create_parser ()))))
   end in
   let all1745 = List.rev !M1745.collected1745 in
   let slice1745 a1745 b1745 =
     List.filteri (fun i1745 _ -> i1745 >= a1745 && i1745 < b1745) all1745
   in
   check "D1745 1 path consts"
     (slice1745 0 8 =
      [
        "/models/m1745;x:streamGenerateContent?alt=sse";
        "/models/m1745(y):streamGenerateContent?alt=sse";
        "/models/m1745&x:streamGenerateContent?alt=sse";
        "/models/m1745%q:streamGenerateContent?alt=sse";
        "/models/models//m1745:streamGenerateContent?alt=sse";
        "skip_thought_signature_validator|4002|https://generativelanguage.googleapis.com/v1beta";
        "thinkingConfig;serviceTier;safetySettings;cachedContent";
        "gemini1745 false true true" ])
   ;
   check "D1745 2 legacy suffix punct"
     (slice1745 8 16 =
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
   check "D1745 3 legacy version caps"
     (slice1745 16 24 =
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
   check "D1745 4 omits majors"
     (slice1745 24 32 =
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
   check "D1745 5 omits live gemma"
     (slice1745 32 40 =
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
   check "D1745 6 fit escape wrap"
     (slice1745 40 48 =
      [
        "872";
        "1745";
        "512";
        "512";
        "32768";
        "32767";
        "-1745";
        "5" ])
   ;
   check "D1745 7 escape tool schema"
     (slice1745 48 56 =
      [
        "512";
        "65536";
        "131073";
        "512";
        "\"1745\"&amp;&lt;&gt;";
        "&amp;quot;1745&amp;quot;";
        "<system-update>\\n \\t \\n</system-update>";
        "<system-update>\\n\\ra1745\\nb1745\\n</system-update>" ])
   ;
   check "D1745 8 tool config media"
     (slice1745 56 64 =
      [
        "{\"text\":\"v1745 \",\"thoughtSignature\":\" \"}";
        "{\"text\":\"\",\"thoughtSignature\":\"s1745\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":[\"1745\"]}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":false}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":\"1745\"}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1745 \"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"AUTO\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\" f1745\"]}}" ])
   ;
   check "D1745 9 media ref bytes"
     (slice1745 64 72 =
      [
        "\240\159\152\128&amp;1745";
        "<system-update>\\n&lt;&lt;1745&gt;&gt;\\n</system-update>";
        "{\"name\":\"f1745\",\"description\":\"\",\"parametersJsonSchema\":{\"type\":\"string1745\"}}";
        "{\"text\":\" \"}";
        "{\"fileData\":{\"mimeType\":\"video/x-msvideo\",\"fileUri\":\"gs://b1745/v1745.avi\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1745 10 media types gs"
     (slice1745 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1745\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"iVBORzE3NDU=\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/json\",\"data\":\"AA1745\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/bmp\",\"data\":\"AA1745\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"====\"}}";
        "{\"inlineData\":{\"mimeType\":\"/png\",\"data\":\"AA1745\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/ogg\",\"data\":\"\"}}" ])
   ;
   check "D1745 11 contents system sig"
     (slice1745 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/x-icon\",\"data\":\"AA1745\"}}";
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1745/v1745.mp4?x=1745#y\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1745\\n</system-update>\"},{\"text\":\"<system-update>\\nt1745\\n</system-update>\"},{\"text\":\"<system-update>\\nu1745\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1745\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"v1745\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1745\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1745\",\"thought\":true},{\"text\":\"t1745\"}]}]" ])
   ;
   check "D1745 12 contents empty lists"
     (slice1745 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1745\"}},{\"text\":\"x1745\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1745\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1745\"}}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1745\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1745\\n</system-update>\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1745\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\nt1745\\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\\r1745\\t\"}]}]" ])
   ;
   check "D1745 13 contents omit emoji"
     (slice1745 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1745\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1745\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1745\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\240\159\152\1281745 &amp; \\\"q\\\"\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\" 1745 \"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\n1745\\t\",\"thought\":true}]}]" ])
   ;
   check "D1745 14 calls signed inputs"
     (slice1745 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s2\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1745\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\" \"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\\t\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1745\",\"name\":\"f\",\"args\":\"1745\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1745\",\"name\":\"f\",\"args\":1745},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1745\",\"name\":\"f\",\"args\":true},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1745\",\"name\":\"f\",\"args\":[1745,\"x1745\"]},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\" \"}}}]}]" ])
   ;
   check "D1745 15 call inputs results"
     (slice1745 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"{\\\"x\\\":1745}\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1745\"}}},{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1745\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1745\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1745\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1745\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1745/v1745.mp4\"}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"next1745\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1745\"}}]}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1745\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1745\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1745\"}}}]}]" ])
   ;
   check "D1745 16 tool content pending"
     (slice1745 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1745\",\"name\":\"f1745/g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\" c1745 \",\"name\":\"f1745\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"\",\"response\":{\"name\":\"\",\"content\":\"r1745\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1745\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1745\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"pre1745\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1745\"}}]}}]}]";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1745\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1745\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1745\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1745\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]" ])
   ;
   check "D1745 17 result omit keep"
     (slice1745 128 136 =
      [
        "{\"temperature\":1.745}";
        "{\"temperature\":-1.0}";
        "{\"topP\":1.0}";
        "{\"topK\":0}";
        "{\"seed\":-1745}";
        "{\"maxOutputTokens\":0}";
        "{\"frequencyPenalty\":-1.745,\"presencePenalty\":1.745}";
        "{\"stopSequences\":[\"\",\"\"]}" ])
   ;
   check "D1745 18 tool content order"
     (slice1745 136 144 =
      [
        "{\"stopSequences\":[\"a1745\",\"a1745\",\"b1745\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":0,\"includeThoughts\":true,\"thinkingLevel\":\"low\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":-1745,\"includeThoughts\":true,\"thinkingLevel\":\"medium\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":32768,\"includeThoughts\":false,\"thinkingLevel\":\"minimal\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"low1745\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"LOW\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"\"}}";
        "{\"cachedContent\":\"cachedContents/abc1745\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}]}" ])
   ;
   check "D1745 19 gen temp top seed"
     (slice1745 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"serviceTier\":\"flex1745\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"serviceTier\":\"priority\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"labels\":{\"\":\"v1745\",\"k1745\":\"\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"safetySettings\":[]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"safetySettings\":null}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"safetySettings\":1745}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"\"},{\"text\":\"\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1745\",\"description\":\"d-f1745\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1745\",\"description\":\"d-g1745\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1745 20 gen budget level body"
     (slice1745 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1745\",\"description\":\"d-f1745\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1745\"]}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1745\"}]}]}";
        "{\"maxOutputTokens\":3490,\"temperature\":-0.0,\"topP\":2.0,\"topK\":-1,\"seed\":1745,\"stopSequences\":[\"x1745\"]}";
        "problem=invalid-request message=ia1745 status=400 code=INVALID_ARGUMENT body={\"error\":{\"message\":\"ia1745\",\"code\":400,\"status\":\"INVALID_ARGUMENT\"}} cause=-";
        "problem=auth message=ua1745 status=401 code=UNAUTHENTICATED body={\"error\":{\"message\":\"ua1745\",\"code\":401,\"status\":\"UNAUTHENTICATED\"}} cause=-";
        "problem=auth message=pd1745 status=403 code=- body={\"error\":{\"message\":\"pd1745\",\"code\":403}} cause=-";
        "problem=rate-limit message=rl1745 status=429 code=- body={\"error\":{\"message\":\"rl1745\",\"code\":429}} cause=-" ])
   ;
   check "D1745 21 body tier labels safety"
     (slice1745 160 168 =
      [
        "problem=internal message=int1745 status=500 code=- body={\"error\":{\"message\":\"int1745\",\"code\":500}} cause=-";
        "problem=internal message=bg1745 status=502 code=- body={\"error\":{\"message\":\"bg1745\",\"code\":502}} cause=-";
        "problem=internal message=de1745 status=504 code=DEADLINE_EXCEEDED body={\"error\":{\"message\":\"de1745\",\"code\":504,\"status\":\"DEADLINE_EXCEEDED\"}} cause=-";
        "problem=invalid-request message=cc1745 status=499 code=- body={\"error\":{\"message\":\"cc1745\",\"code\":499}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"message\":\"\",\"code\":400}} cause=-";
        "problem=unknown message=m1745 status=- code=429 body={\"error\":{\"message\":\"m1745\",\"code\":\"429\"}} cause=-";
        "problem=invalid-request message=m1745 status=400 code=- body={\"error\":{\"message\":\"m1745\",\"code\":400.5}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":[]} cause=-" ])
   ;
   check "D1745 22 body system tools choice"
     (slice1745 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":1745} cause=-";
        "problem=invalid-request message=m1745 status=400 code=- body={\"error\":{\"message\":\"m1745\",\"code\":400,\"details\":[{\"x\":1745}]}} cause=-";
        "problem=invalid-request message=m1745 status=400 code=invalid_argument body={\"error\":{\"message\":\"m1745\",\"code\":400,\"status\":\"invalid_argument\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=\"e1745\" cause=-";
        "stop";
        "length";
        "content-filter";
        "content-filter" ])
   ;
   check "D1745 23 error codes status"
     (slice1745 176 184 =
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
   check "D1745 24 error fields top"
     (slice1745 184 192 =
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
   check "D1745 25 finish mapping terminal"
     (slice1745 192 200 =
      [
        "in=3490. out=1745. noncached=3490. cached=- reasoning=- total=5235. cost=- src=-";
        "in=- out=5235. noncached=- cached=- reasoning=1745. total=5235. cost=- src=-";
        "in=1745. out=- noncached=1745. cached=- reasoning=- total=3490. cost=- src=-";
        "in=1745. out=- noncached=0. cached=3490. reasoning=1745. total=1745. cost=- src=-";
        "in=1745. out=3490. noncached=1745. cached=- reasoning=1745. total=5235. cost=- src=-";
        "in=-1745. out=1745. noncached=-1745. cached=- reasoning=- total=0. cost=- src=-";
        "in=3490.5 out=- noncached=3490.5 cached=- reasoning=- total=1745.9 cost=- src=-";
        "in=1745. out=- noncached=1745. cached=- reasoning=- total=1745. cost=1745. src=provider" ])
   ;
   check "D1745 26 filtered usage single"
     (slice1745 200 208 =
      [
        "in=1745. out=- noncached=1745. cached=- reasoning=- total=1745. cost=- src=-";
        "None";
        "in=3490. out=3490. noncached=1745. cached=1745. reasoning=1745. total=3490. cost=1.745 src=provider";
        "in=- out=1745. noncached=- cached=- reasoning=- total=1745. cost=- src=-";
        "in=- out=1745. noncached=- cached=- reasoning=- total=1745. cost=2.745 src=provider";
        "in=1745. out=18. noncached=1745. cached=- reasoning=- total=1763. cost=- src=-";
        "in=1745. out=3. noncached=1645. cached=100. reasoning=- total=1748. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1795. total=- cost=- src=-" ])
   ;
   check "D1745 27 usage combos continued"
     (slice1745 208 216 =
      [
        "in=1745. out=- noncached=1745. cached=- reasoning=- total=1745. cost=2.189 src=provider";
        "in=- out=5235. noncached=- cached=- reasoning=- total=5235. cost=- src=-";
        "1745.";
        "0.";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1745 native=None ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish stop raw=STOP usage=None native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 pre1745 native=None | Text_end text-0 native=None | Tool_call c1745 f {\"x\":1745} native=None ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] ";
        "Ok[2] Tool_call c1 f {} native=None | Tool_call c2 g {\"y\":1745} native=None" ])
   ;
   check "D1745 28 continued sum parser"
     (slice1745 216 224 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 t1745 native=google={\"thoughtSignature\":\"sig1745\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[1] Tool_call c1745 f \"1745\" native=None";
        "Ok[1] Tool_call c1745 f [1745] native=None";
        "Ok[1] Tool_call c1745 f null native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call c1745 f {} native=None" ])
   ;
   check "D1745 29 parser calls args"
     (slice1745 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"data\":\"AA1745\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\",\"data\":1745}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=BLOCKLIST usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}" ])
   ;
   check "D1745 30 parser parts candidates"
     (slice1745 232 240 =
      [
        "Error problem=internal message=m1745 status=503 code=UNAVAILABLE body={\"error\":{\"message\":\"m1745\",\"code\":503,\"status\":\"UNAVAILABLE\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1745 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1745 native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 hi1745 native=None | Text_end text-0 native=None | Tool_call c1745 f {} native=google={\"thoughtSignature\":\"cs1745\"}" ])
   ;
   check "D1745 31 seq next sse"
     (slice1745 240 248 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1745 native=None ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish content-filter raw=RECITATION usage=None native=None";
        "Ok[1] Tool_call c1745 f {} native=None ;; Error problem=internal message=m1745 status=500 code=- body={\"error\":{\"message\":\"m1745\",\"code\":500}} cause=- ;; finish: Ok[0] ";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0]  ;; next:Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1745 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1745 native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[0] " ])
   ;
   check "D1745 32 sse seq text finish"
     (slice1745 248 256 =
      [
        "Error problem=internal message=m1745 status=503 code=- body={\"error\":{\"message\":\"m1745\",\"code\":503}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=in=3490. out=2. noncached=3490. cached=- reasoning=- total=3492. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1745 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1745 native=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1745 native=google={\"thoughtSignature\":\"rs1745\"} ;; Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1745\"} | Tool_call c1745 f {} native=google={\"thoughtSignature\":\"cs1745\"} ;; Ok[0]  ;; finish: Ok[1] Finish tool-calls raw=STOP usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1746 Ai_core four-hundred-twelfth
     deep boundary remainder: rotation D1743
     Ai_core four-hundred-eleventh/D1744
     Provider_openai four-hundred-eleventh/D1745
     Provider_gemini four-hundred-eleventh, this
     Ai_core four-hundred-twelfth, next
     D1747 Provider_openai four-hundred-twelfth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1743-D1745 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with four
     hundred and eleven prior faces still has
     a full remainder (167/256 values differ
     from D1743 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1743 with
     1746/3492 values (gen1746 flips 190/190
     gen575 pairs reverse b->a, opposite D1743
     base direction, same base as D1740;
     pair142 forward exception
     per D1743 state,
     illegal-backslash spelling
     normalized x1 value-preserving,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/backslash/n/t/u/x,
     tier missing measured forward-noexc
     188, forward+single best 187 pair0,
     reverse-noexc 1,
     reverse+single best 0 pair142,
     forward-adjusted-noexc 188,
     forward-adjusted+single best 187
     pair0, unique zero tier rev+exc,
     no no-exception zero tier,
     see gen1746.py):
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
  (let module A1746 = Ai_core in
   let module M1746 = Ai_core.Media in
   let module C1746 = Ai_core.Cache_policy in
   let js1746 = Json.to_string in
   let parse1746 s1746 =
     match Json.parse s1746 with Ok j1746 -> j1746 | Error _ -> failwith s1746
   in
   let b1746 = string_of_bool in
   let mjs1746 =
     let rec go1746 = function
       | Message.Null -> "null"
       | Message.Bool x1746 -> string_of_bool x1746
       | Message.Int i1746 -> string_of_int i1746
       | Message.Float f1746 -> string_of_float f1746
       | Message.String s1746 -> "\"" ^ s1746 ^ "\""
       | Message.Array xs1746 ->
           "[" ^ String.concat "," (List.map go1746 xs1746) ^ "]"
       | Message.Object fs1746 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1746, v1746) -> "\"" ^ k1746 ^ "\":" ^ go1746 v1746) fs1746)
           ^ "}"
     in
     go1746
   in
   let fo1746 = function None -> "None" | Some f1746 -> string_of_float f1746 in
   let hex1746 s1746 =
     String.concat ""
       (List.init (String.length s1746)
          (fun i1746 -> Printf.sprintf "%02x" (Char.code s1746.[i1746])))
   in
   let collected1746 = ref [] in
   let p1746 _label1746 v1746 = collected1746 := v1746 :: !collected1746 in
  (
  (* token *)
  p1746 "sub zero neg" (fo1746 (A1746.subtract_tokens (Some (-1746.)) (Some 1746.)));
  p1746 "sub inf neginf" (fo1746 (A1746.subtract_tokens (Some infinity) (Some infinity)));
  p1746 "sub nan" (fo1746 (A1746.subtract_tokens (Some 1746.) (Some nan)));
  p1746 "sub tiny" (fo1746 (A1746.subtract_tokens (Some 1746.5) (Some 3492.)));
  p1746 "sum frac pair" (fo1746 (A1746.sum_tokens [Some 1.746; Some 0.431; Some (-1.)]));
  p1746 "sum big" (fo1746 (A1746.sum_tokens [Some 1e308; Some (-1e308)]));
  p1746 "sum two none" (fo1746 (A1746.sum_tokens [None; Some 1746.; None]));
  p1746 "sum cancel" (fo1746 (A1746.sum_tokens [Some (-1746.); Some 1746.; Some 0.5]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1746 "visible neg o" (string_of_float (A1746.visible_output_tokens (usage (Some 5238.) (Some 1746.))));
  p1746 "visible r half" (string_of_float (A1746.visible_output_tokens (usage (Some 0.) (Some (-1746.)))));
  p1746 "visible neg pos r" (string_of_float (A1746.visible_output_tokens (usage None (Some 1746.))));
  p1746 "visible none r" (string_of_float (A1746.visible_output_tokens (usage (Some (-3492.)) (Some (-1746.)))));
  (* tool result *)
  p1746 "trv text type" (js1746 (A1746.tool_result_value ~result_type:"json" (Json.Array [])));
  p1746 "trv default type" (js1746 (A1746.tool_result_value (Json.Object [("a1746", Json.Bool true)])));
  p1746 "trv empty type" (js1746 (A1746.tool_result_value ~result_type:"content" (Json.String "x1746")));
  p1746 "trv caps error" (js1746 (A1746.tool_result_value ~result_type:"Error" (Json.Number "1746")));
  List.iter (fun s -> p1746 ("is_trv2 "^s) (b1746 (A1746.is_tool_result_value (parse1746 s))))
    [{|{"type":"error","value":1746}|}; {|{"type":"json","value":null}|};
     {|{"type":"content","value":"1746"}|}; {|{"type":"content","value":[{"type":"file","id":"f1746"}]}|};
     {|{"type":"content","value":[{"type":"text","text":1746}]}|};
     {|{"type":1746,"value":"x"}|};
     {|[]|}; {|"x1746"|}; {|{"value":1746}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1746 ("san2 "^l) (hex1746 (A1746.sanitize_surrogates s)))
    [("f5","\xf5\x88\x98\xa0");("ed a0 trunc","\xed\xa0");("c0 af","\xc0\xaf");
     ("e1 80 80","\xe1\x80\x80");("f4 90 over","\xf4\x90\x80\x80");
     ("pair max","\xed\xaf\xbf\xed\xbf\xbf");("low high","a\xed\xb0\x80\xed\xa0\x80b");
     ("tab nul","y1746\t\x00x");("del bs","\x7f\x08");("snow","\xe2\x9d\x84")];
  p1746 "sanjson str top" (js1746 (A1746.sanitize_json (Json.String "\xed\xa0\x80b1746")));
  p1746 "sanjson key surrogate" (js1746 (A1746.sanitize_json (Json.Object [("\xed\xb0\x80k1746",Json.Number "3492")])));
  p1746 "sanjson nested arr" (js1746 (A1746.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1746",Json.Array [Json.Object [("c1746",Json.String "1746\xed\xa0\x80")]])]])])));
  (* allow *)
  p1746 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1746.Allow.all land lnot A1746.Allow.atom) (A1746.Allow.atom land A1746.Allow.collection) (A1746.Allow.special lor A1746.Allow.bool) 1746 (A1746.Allow.neg_infinity lor A1746.Allow.infinity) (A1746.Allow.obj land A1746.Allow.arr) (A1746.Allow.str land A1746.Allow.bool) (A1746.Allow.num lor A1746.Allow.obj));
  (* repair *)
  List.iter (fun s -> p1746 ("repair2 "^String.escaped s) (String.escaped (A1746.repair_json s)))
    [{|{"j":[1746,],}|}; "{'k':3492}"; {|"\ud800\udc00"|}; {|"\u1746x"|}; "\"a\\fb\"";
     "[null,true,]"];
  (* parse_partial *)
  let pp ?allow s = try js1746 (match allow with None -> A1746.parse_partial s | Some a -> A1746.parse_partial ~allow:a s)
    with A1746.Partial_json m -> "Partial:"^m | A1746.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1746 ("pp2 "^String.escaped s) (pp s))
    ["0b1746"; "[1746,3492}"; {|{"a":1746]|}; "\"x1746\"y"; "[1746;3492]"; "nul1746"; "tru1746"; "fals1746";
     "[1746.]"; "-.1746"; "1746e-"; "1746."; "\"s1746"; "[1746,3492,]"; {|{a:1746}|};
     "[1746e-999]"; "\n [ 1746 ] \n"];
  p1746 "pp allow num str2" (pp ~allow:A1746.Allow.num "\"s1746\"");
  p1746 "pp allow str num2" (pp ~allow:A1746.Allow.str "1746");
  p1746 "pp allow arr obj2" (pp ~allow:A1746.Allow.arr "true");
  p1746 "pp allow obj arr2" (pp ~allow:A1746.Allow.obj "[1746]");
  p1746 "pp allow inf neg2" (pp ~allow:A1746.Allow.infinity "Infinity");
  p1746 "pp allow neginf pos2" (pp ~allow:A1746.Allow.neg_infinity "-Infinity");
  p1746 "pp allow zero arr2" (pp ~allow:0 "1746");
  p1746 "pp allow atom arr2" (pp ~allow:A1746.Allow.atom "[1746]");
  (* merge *)
  p1746 "merge patch scalar over obj" (js1746 (A1746.merge_json (parse1746 {|{"a":{"b":1746,"c":3492}}|}) (parse1746 {|{"a":3492}|})));
  p1746 "merge arr over arr" (js1746 (A1746.merge_json (parse1746 {|{"a":[1746,3492]}|}) (parse1746 {|{"a":[3492]}|})));
  p1746 "merge empty obj patch" (js1746 (A1746.merge_json (parse1746 {|{"a":1746,"b":3492}|}) (parse1746 {|{"c":5238}|})));
  p1746 "merge null base" (js1746 (A1746.merge_json (Json.Array [Json.Number "1746"]) (parse1746 {|{"a":1746}|})));
  p1746 "merge deep keep sibling" (js1746 (A1746.merge_json (parse1746 {|{"a":{"b":{"d":1746},"c":3492}}|}) (parse1746 {|{"a":{"b":{"d":3492}}}|})));
  p1746 "merge when in patch only" (js1746 (A1746.merge_json (parse1746 {|{"a":1746}|}) (parse1746 {|{"when":{"x":1746},"a":3492}|})));
  p1746 "merge num base obj patch" (js1746 (A1746.merge_json (Json.Number "1746") (parse1746 {|{"a":1746}|})));
  (* cost_matches *)
  let cm w facts = match A1746.cost_matches (parse1746 w) facts with None -> "None" | Some v -> b1746 v in
  p1746 "cm any empty2" (cm {|{"all":[]}|} []);
  p1746 "cm all both true" (cm {|{"all":[{"x":{"equals":1746}},{"y":{"equals":3492}}]}|} [("x",A1746.Fact_number 1746.);("y",A1746.Fact_number 3492.)]);
  p1746 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1746}},{"y":{"equals":3492}}]}|} [("x",A1746.Fact_number 1746.)]);
  p1746 "cm not missing" (cm {|{"not":{"x":{"equals":1746}}}|} []);
  p1746 "cm not scalar" (cm {|{"not":1746}|} []);
  p1746 "cm gt inf bound" (cm {|{"x":{"gt":-1e999}}|} [("x",A1746.Fact_number 1746.)]);
  p1746 "cm equals num vs str" (cm {|{"x":{"equals":"s1746"}}|} [("x",A1746.Fact_number 1746.)]);
  p1746 "cm in nums" (cm {|{"x":{"in":["a1746","b1746"]}}|} [("x",A1746.Fact_string "c1746")]);
  p1746 "cm lt str bound" (cm {|{"x":{"lt":"3492"}}|} [("x",A1746.Fact_number 1746.)]);
  p1746 "cm gte eq bound" (cm {|{"x":{"gte":3492}}|} [("x",A1746.Fact_number 3492.)]);
  p1746 "cm lte over" (cm {|{"x":{"lte":1746}}|} [("x",A1746.Fact_number 3492.)]);
  p1746 "cm unknown key cond" (cm {|{"x":{"between":1746}}|} [("x",A1746.Fact_number 3492.)]);
  (* override/factor *)
  p1746 "override overrides null" (js1746 (A1746.cost_override (parse1746 {|{"price":1746,"overrides":"x1746"}|}) []));
  p1746 "override string item" (js1746 (A1746.cost_override (parse1746 {|{"price":1746,"overrides":[1746]}|}) []));
  p1746 "override no when match" (js1746 (A1746.cost_override (parse1746 {|{"price":1746,"overrides":[{"price":3492},{"when":{},"price":5238}]}|}) []));
  p1746 "override when missing fact" (js1746 (A1746.cost_override (parse1746 {|{"price":1746,"overrides":[{"when":{"x":{"equals":1746}},"price":3492},{"price":5238}]}|}) [("x",A1746.Fact_number 1746.)]));
  let cf f path = string_of_float (A1746.cost_factor_at (parse1746 f) path) in
  p1746 "cf bool leaf" (cf {|{"a":true}|} ["a"]);
  p1746 "cf deep num" (cf {|{"a":{"b":3492}}|} ["a";"b";"c"]);
  p1746 "cf scalar mid path" (cf {|{"a":[1746]}|} ["a";"b"]);
  p1746 "cf numeric string" (cf {|{"a":"1746.5x"}|} ["a"]);
  p1746 "cf empty path obj" (cf {|{"a":1746}|} []);
  p1746 "cf arr leaf" (cf {|{"a":[1746,3492]}|} ["a"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1746.estimate_cost (parse1746 cost) u facts) in
  let u = A1746.empty_cost_usage in
  p1746 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 3492.; cache_read_input_tokens=Some 1746.} []);
  p1746 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some (-1746.)} []);
  p1746 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 3492.; reasoning_tokens=Some 1746.} []);
  p1746 "est websearch zero" (est {|{"webSearch":{"price":1746}}|} {u with web_searches=Some 0.} []);
  p1746 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1746}]}|}
    {u with input_tokens=Some 1746.} [("x",A1746.Fact_number 2.)]);
  p1746 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1746}}}|} {u with media=[("audio","input",[("minutes",3492.)])]} []);
  p1746 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 3492000.; input_tokens=Some 3492.} []);
  p1746 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some nan} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1746.Fact_string s->s|A1746.Fact_number n->string_of_float n|A1746.Fact_bool x->b1746 x))
    (A1746.cost_facts ~usage:usg ~body:(parse1746 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1746 "facts tier string" (facts {|{"service_tier":"priority1746","speed":"slow1746"}|} Turn.empty_usage None);
  p1746 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1746h"));
  p1746 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 3492.; cacheReadInputTokens=Some 1746.} None);
  p1746 "trim no slash" (String.escaped (A1746.trim_base_url "http://h1746/api"));
  p1746 "trim empty" (String.escaped (A1746.trim_base_url ""));
  p1746 "encode reserved" (A1746.encode_uri_component "a/b?c#d");
  p1746 "encode tilde bang" (A1746.encode_uri_component "~1746._-");
  p1746 "encode space pct" (A1746.encode_uri_component "x y%z1746");
  List.iter (fun s -> p1746 ("valid2 "^s) (b1746 (A1746.valid_url s)))
    ["https://h1746:443/x"; "ws://h/x1746"; "http://h/%zz"; "http://-h1746";
     "https://h/p?1746"; "http://[::1]:1746"; "http://h:1746x"; "http://h..1746"];
  p1746 "query append second" (A1746.apply_query "http://h/p?x=1746#frag" [("z",[""])]);
  p1746 "query empty val" (A1746.apply_query "http://h/p" [("b",["v1746"])]);
  p1746 "query dup keys list" (A1746.apply_query "http://h/p?a=0&a=1" [("a",["1746"]);("b",["3492"])]);
  p1746 "query multi vals2" (A1746.apply_query "http://h/p" [("a",["1746";"3492"]);("b",[])]);
  p1746 "render slash path" (match A1746.endpoint_render ~base_url:"http://h/api" ~path:"/v1746" () with Ok s->s|Error e->e);
  p1746 "render query list" (match A1746.endpoint_render ~base_url:"http://h" ~path:"/v1746/" ~query:[("a",["1746";"3492"])] () with Ok s->s|Error e->e);
  p1746 "render no base path" (match A1746.endpoint_render ~path:"" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1746.history_message = { role; content } in
  let call id name ns pe = A1746.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1746.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1746.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1746.History_text t -> "text:"^t | A1746.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1746.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1746 r.result | A1746.History_file j -> "file:"^js1746 j) m.content)^"]") msgs) in
  let txt v = parse1746 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1746 "norm call result same msg" (show (A1746.normalize_tool_history [msg "user" [A1746.History_text "first1746"]; msg "assistant" [call "c1746" "f1746" None false];
    msg "tool" [res "c1746" "f1746" None false (txt "ok1746")]]));
  p1746 "norm pe call only" (show (A1746.normalize_tool_history [msg "assistant" [call "1746" "h1746" None true]; msg "tool" [res "1746" "h1746" None true (txt "ok1746")]]));
  p1746 "norm dup result" (show (A1746.normalize_tool_history [msg "assistant" [call "1746" "f" None false; call "3492" "g" None false];
    msg "tool" [res "1746" "f" None false (txt "a1746"); res "3492" "g" None false (txt "dup1746")]]));
  p1746 "norm system only" (show (A1746.normalize_tool_history [msg "developer" [A1746.History_text "dev1746"]]));
  p1746 "norm file part" (show (A1746.normalize_tool_history [msg "user" [A1746.History_file (parse1746 {|{"uri":"u1746.pdf","mime":"application/pdf"}|})]]));
  p1746 "norm ns mismatch" (show (A1746.normalize_tool_history [msg "assistant" [call "1746" "f" (Some "a1746") false];
    msg "tool" [res "1746" "f" (Some "b1746") false (txt "x1746")]]));
  p1746 "norm assistant mid" (show (A1746.normalize_tool_history [msg "user" [A1746.History_text "mid1746"]; msg "tool" [res "1746" "f" None false (txt "x1746")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1746.Fold_text t -> "T:"^t.text | A1746.Fold_reasoning r -> "R:"^r.text
    | A1746.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1746.Fold_tool_result r -> "Res:"^r.id
    | A1746.Fold_compaction c -> "Comp:"^c.provider) (A1746.fold_content st)) in
  let fold evs = let st = A1746.fold_empty () in List.iter (fun e -> ignore (A1746.fold_reduce st e)) evs; st in
  p1746 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1746";text="a1746";native=None};
    Turn.Reasoning_delta{id="1746";text="r1746";native=None}; Turn.Text_delta{id="1746";text="b1746";native=None}]));
  p1746 "fold complete stop" (match A1746.fold_complete (fold [Turn.Text_delta{id="1";text="yo1746";native=None};
    Turn.Text_delta{id="2";text="more1746";native=None}]) with Some _ -> "some" | None -> "none");
  p1746 "fold partial reasoning" (match A1746.partial_of_fold (fold [Turn.Text_delta{id="1746";text="part1746";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1746 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1746a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1746a";name="g1746";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1746.fold_tool_call) -> c.id) (A1746.fold_tool_calls st)));
  p1746 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=Some "ghost1746";native=None}]));
  p1746 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=Some "fin1746";native=None}; Turn.Text_delta{id="1";text="b1746";native=None}]));
  p1746 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=Some "r1746";native=None}]));
  (* secret/auth *)
  let module Au1746 = A1746.Auth in
  p1746 "secret placeholder2" (b1746 (A1746.Secret.is_placeholder (A1746.Secret.make "changeme1746")) ^ b1746 (A1746.Secret.is_placeholder (A1746.Secret.make "1746"))
    ^ A1746.Secret.to_string (A1746.Secret.make "sk-real") ^ js1746 (A1746.Secret.to_json (A1746.Secret.make "sk-real")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1746.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1746 "auth get header exact" (match Au1746.get_header [("X-A","1746");("x-a","3492")] "X-A" with Some v -> v | None -> "none");
  p1746 "auth set replace dup" (hdrs (Au1746.set_header [("X-A","1746");("x-a","3492")] "X-C" "5238"));
  p1746 "auth remove exact" (hdrs (Au1746.remove_header [("X-A","1746");("X-B","3492")] "X-A"));
  p1746 "auth bearer value" (apply (Au1746.bearer " ") []);
  p1746 "auth header empty name" (apply (Au1746.header "" "v1746") []);
  p1746 "auth api_key env first" (apply (Au1746.from_authentication ~env:(fun n -> if n="K1" then Some "v1746" else None) (Au1746.api_key ["K1";"K2"]) None) []);
  p1746 "auth api_key env none" (apply (Au1746.from_authentication ~env:(fun _ -> Some "env1746") (Au1746.api_key ["K1746"]) (Some None)) []);
  p1746 "auth api_key explicit none" (apply (Au1746.from_authentication ~env:(fun _ -> Some "env1746") (Au1746.api_key ["K"]) (Some (Some ""))) []);
  p1746 "auth custom error" (apply (Au1746.custom (fun _ -> Error (Au1746.missing ""))) [("a1746","b1746")]);
  p1746 "auth and_then both ok" (apply (Au1746.and_then (Au1746.header "a" "1746") (Au1746.header "b" "3492")) []);
  p1746 "auth or_else second" (apply (Au1746.or_else (Au1746.header "b" "1746") (Au1746.header "c" "3492")) []);
  p1746 "auth to_ai_error named" (let (t,m) = Au1746.to_ai_error (Au1746.missing "") in t^":"^m);
  p1746 "auth config env set" (apply (Au1746.credential_bearer (Au1746.config ~env:(fun _ -> None) "K1746")) []);
  (* media *)
  p1746 "kind forms4" (String.concat "," (List.map M1746.kind_of ["image/gif";"audio/mpeg";"video/mp4";"application/pdf";"text/plain";"image/png "]));
  List.iter (fun (l,s) -> p1746 ("detect2 "^l) (match M1746.detect_media_type s with Some t -> t | None -> "none"))
    [("gif89","GIF89a");("riff webp","RIFF\x00\x00\x00\x00WEBP");("pdf1746","%PDF-1.7");
     ("png sig","\x89PNG");("mp3 sig","ID3")];
  List.iter (fun s -> p1746 ("ext2 "^s) (match M1746.media_type_extension s with Some t -> t | None -> "none"))
    ["image/jpeg";"audio/mpeg";"video/mp4";"application/pdf";"image/svg+xml"];
  p1746 "filetype upper ext" (match M1746.file_media_type "junk1746" "photo1746.JPG" with Some t -> t | None -> "none");
  p1746 "filetype dotfile" (match M1746.file_media_type "junk1746" ".png" with Some t -> t | None -> "none");
  let asset a = a.M1746.media_type ^ "|" ^ (match a.M1746.source with M1746.Bytes r -> "bytes:"^hex1746 r.data | M1746.Base64 r -> "b64:"^r.data | M1746.Url r -> "url:"^r.url | M1746.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1746.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1746 ("dataurl4 "^s) (tryasset (fun () -> M1746.from_data_url s)))
    ["data:image/jpeg;base64,/9j/1746"; "data:audio/mpeg;base64,SUQz";
     "data:image/png;base64,QQ"; "data:text/plain,hi1746"];
  p1746 "parse data url b64" (match M1746.parse_data_url "data:image/png;base64,QQ==" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1746 ("isb64d "^String.escaped s) (b1746 (M1746.is_base64 s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ==
"; "+/8="];
  List.iter (fun s -> p1746 ("decodeheadd "^String.escaped s) (hex1746 (M1746.base64_decode_head s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ"];
  p1746 "b64 encode3" (String.concat "," (List.map M1746.base64_encode ["x"; "xy"; "xyz"; "\xff\xfe"; "1746"]));
  p1746 "make string url" (tryasset (fun () -> M1746.make (M1746.String_input "https://h/x1746.png")));
  p1746 "make bytes png" (tryasset (fun () -> M1746.make (M1746.Bytes_input "\x89PNG1746")));
  p1746 "image data url" (tryasset (fun () -> M1746.image (M1746.String_input "https://h/x1746.gif")));
  p1746 "inline bytes2" (match M1746.inline (M1746.bytes ~media_type:"image/jpeg" "\xff\xd8") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1746 "inline url" (match M1746.inline (M1746.url ~media_type:"image/png" "https://h/i1746.png") with Some _ -> "some" | None -> "none");
  p1746 "is_image forms2" (String.concat "," (List.map (fun mt -> b1746 (M1746.is_image_asset (M1746.url ~media_type:mt "http://h")))
    ["image/gif";"image/png";"video/mp4";"text/plain"]));
  p1746 "source b64 json" (js1746 (M1746.source_to_json (M1746.Bytes {data="";media_type="image/png"})));
  p1746 "source ref json" (js1746 (M1746.source_to_json (M1746.Url {url="https://h/y1746.png";media_type=None;expires_at=None})));
  p1746 "source of json ref" (match M1746.source_of_json (parse1746 {|{"type":"ref","provider":"google","id":"f1746"}|}) with Some s -> js1746 (M1746.source_to_json s) | None -> "none");
  p1746 "asset json plain" (js1746 (M1746.asset_to_json (M1746.url ~media_type:"image/png" "https://h/a1746.png")));
  p1746 "local https ok" (match M1746.local_file_rejection (M1746.url "https://h/x1746.png") with Some m -> m | None -> "none");
  p1746 "expires set" (fo1746 (M1746.expires_at (M1746.url "https://h/x")));
  p1746 "from tool file https" (asset (M1746.from_tool_file ~uri:"https://h/t1746.png" ~mime:"image/png"));
  (* cache *)
  let expl e = match e with C1746.No_explicit -> "none" | C1746.Explicit_all -> "all" | C1746.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1746 ("gateway4 "^s) (expl (C1746.gateway_cache s)))
    ["anthropic/claude-1746"; "openai/gpt-1746"; "google/gemini-1746"; "mistral/x1746"; "groq/x1746"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1746.r_tools r.C1746.r_system
    (match r.C1746.r_messages with None -> "none" | Some C1746.Latest_user_message -> "user" | Some C1746.Latest_assistant -> "asst" | Some (C1746.Tail n) -> "tail"^string_of_int n) in
  p1746 "resolve object tail" (resolved (C1746.resolve (Some (C1746.Object {tools=Some true;system=Some true;messages=Some (Some (C1746.Tail 3));ttl=Some "5m"}))));
  p1746 "resolve object none-msg" (resolved (C1746.resolve (Some (C1746.Object {tools=Some true;system=Some true;messages=Some (Some C1746.Latest_user_message);ttl=Some "1h"}))));
  p1746 "resolve absent" (resolved (C1746.resolve (Some (C1746.Object {tools=None;system=None;messages=None;ttl=None}))));
  p1746 "select no-explicit auto" (resolved (C1746.select_policy C1746.Explicit_all None));
  p1746 "select targets auto2" (resolved (C1746.select_policy (C1746.Explicit_targets {targets=["tools"];max_breakpoints=Some 2}) None));
  let part kind cache : C1746.part = { kind; cache } in
  let hint ttl : C1746.hint = { ttl } in
  let req tools system messages cache explicit : C1746.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1746:C1746.part) = p1746.kind^(match p1746.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1746.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1746.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1746.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1746.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1746.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1746.messages)^"]" in
  let msgc role kinds : C1746.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1746 "cache auto tools sys" (showreq (C1746.apply (req [C1746.Namespace{name="ns1746";tools=[C1746.Tool{name="a1746";cache=None}]};C1746.Tool{name="b1746";cache=None}]
    [part "text" None] [msgc "assistant" ["text"]; msgc "user" ["image"]] (Some C1746.Auto) C1746.Explicit_all)));
  p1746 "cache manual tool hint2" (showreq (C1746.with_manual (req [C1746.Tool{name="t1746";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1746.Explicit_all)
    {C1746.tool_hints=[(0,hint None)];system_hints=[];message_hints=[((0,0),hint (Some "5m"))]}));
  p1746 "cache manual mixed oob" (showreq (C1746.with_manual (req [] [] [] None C1746.Explicit_all)
    {C1746.tool_hints=[(1746,hint None)];system_hints=[(-1,hint None)];message_hints=[((1746,0),hint None)]}));
  p1746 "breakpoints cap0" (let bp = C1746.new_breakpoints ~cap:1 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1746.max_breakpoints);
  p1746 "cache control hint5m" (let bp = C1746.new_breakpoints () in
    match C1746.cache_control bp (Some (hint None)) with Some j -> mjs1746 j | None -> "none");
  p1746 "cache control drain" (let bp = C1746.new_breakpoints ~cap:1 () in
    let first = C1746.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1746.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1746 "places none policy" (b1746 (C1746.places_markers (req [] [] [] (Some C1746.Auto) C1746.Explicit_all)));
  p1746 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1746 v) (C1746.openai_ttl_fields C1746.Explicit_all (Some (C1746.Object {tools=None;system=None;messages=None;ttl=Some "5m"})))));
  p1746 "manual of applied2" (let r = C1746.apply (req [C1746.Tool{name="t1746";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1746.Auto) C1746.Explicit_all) in
    let m = C1746.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1746 "partial to json2" (js1746 (A1746.partial_to_json {A1746.text="hi1746"}));
  p1746 "partial of json text" (match A1746.partial_of_json (parse1746 {|{"text":"","extra":1746}|}) with Some x -> x.text | None -> "none");
  p1746 "partial of json scalar" (match A1746.partial_of_json (parse1746 {|{"text":null}|}) with Some x -> x.text | None -> "none");
  p1746 "with partial set" (let e = {A1746.reason_tag="Y1746";message="m1746";partial=None} in
    match (A1746.with_partial e (Some {A1746.text="new1746"})).partial with Some x -> x.text | None -> "none");
  p1746 "with partial keep" (let e = {A1746.reason_tag="Y1746";message="m1746";partial=Some {A1746.text="old1746"}} in
    match (A1746.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1746 = A1746.Extraction in
  p1746 "ext consts2" (E1746.provider ^ "|" ^ E1746.route_name ^ "|" ^ string_of_int (List.length E1746.answer_types));
  p1746 "ext endpoint plain" (E1746.endpoint_path "a/b/c1746" ^ "|" ^ E1746.endpoint_path "/");
  p1746 "ext body plain" (js1746 (E1746.body ~model_id:"m1746" ~input:"input1746" ~fields:[("h1746", parse1746 {|{"type":"text"}|});("i1746", parse1746 {|{"type":"list"}|})] ()));
  p1746 "ext validate bogus" (match E1746.validate_fields [("f1746", parse1746 {|{"type":"text"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1746 "ext is answer3" (String.concat "," (List.map (fun t -> b1746 (E1746.is_answer_type t)) ["text";"number";"date";"list"]));
  let dec t s = match E1746.decode_answer t (parse1746 s) with Ok j -> js1746 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1746 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":"x1746"}|}); ("number",{|{"value":1746.5}|});
     ("date",{|{"value":"2027-01-01"}|}); ("list",{|{"value":[1746]}|});
     ("estimate",{|{"value":1746}|}); ("boolean",{|{"value":true}|})];
  let resp fields env = match E1746.decode_response ~fields (parse1746 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1746 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1746 u.inputTokens^"/"^fo1746 u.outputTokens^"/"^fo1746 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1746 "ext resp two fields" (resp [("f",parse1746 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1746"}},"usage":{"inputTokens":1746,"outputTokens":3492,"totalTokens":5238}}}|});
  p1746 "ext resp extra answer" (resp [("f",parse1746 {|{"type":"text"}|})]
    {|{"result":{"answers":{"g":{"value":"x1746"}}}}|});
  p1746 "ext resp empty env" (resp [("f",parse1746 {|{"type":"text"}|})] {|{}|});
  (* compaction *)
  let module Cp1746 = A1746.Compaction in
  p1746 "comp part full" (match Cp1746.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1746");("id",Message.String "i1746");("encrypted",Message.String "enc1746")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1746 "comp part summary only2" (match Cp1746.part_of_json (Message.Object [("provider",Message.String "p1746")]) with
    Some c -> c.provider | None -> "none");
  p1746 "comp part null" (match Cp1746.part_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1746 "comp resp with usage" (match Cp1746.response_of_json (Message.Object [("replacement",Message.Array [Message.Object [("type",Message.String "text")]]);("usage",Message.Object [("inputTokens",Message.Int 3492)])]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1746 (u <> None) | None -> "none");
  p1746 "comp resp scalar" (match Cp1746.response_of_json (Message.Object []) with
    Some _ -> "some" | None -> "none");
  p1746 "comp can forms2" (String.concat "," (List.map (fun m -> b1746 (Cp1746.can_compact ?mechanism:m Cp1746.no_compact_api))
    [Some "trigger"; Some "auto1746"; None]));
  p1746 "comp unsupported trigger2" (match Cp1746.unsupported_compaction ~provider:"p1746" ~route:"r1746" ~mechanism:"trigger1746" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1746 "comp unsupported endpoint2" (match Cp1746.unsupported_compaction ~provider:"p1746" ~route:"r1746" ~mechanism:"auto1746" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1746 = A1746.Request_encoding in
  p1746 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1746.of_string s with Some e -> Re1746.to_string e | None -> "none")
    ["gzip";"zstd";"BR";"none1746"]));
  p1746 "enc threshold2" (string_of_int (Re1746.fast_gzip_threshold mod 1746));
  p1746 "enc headers gzip" (let (hs, body) = Re1746.headers ~encoding:Re1746.Gzip "hi1746" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1746 "enc compress small" (match Re1746.compress "x1746" (Some Re1746.Zstd) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1746 "enc compress none enc" (match Re1746.compress "" (Some Re1746.None_encoding) with Some _ -> "some" | None -> "none");
  p1746 "enc decompress plain" (match Re1746.decompress Re1746.Zstd "not-zstd1746" with Some s -> s | None -> "none");
  (* route *)
  let module R1746 = A1746.Route_adapter in
  let proto : (Json.t, string, int) R1746.protocol = { id="p3492";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1746.http ~name:"n1746" ~kind:"k1746" ~protocol:proto ~path:"/v1746/" in
  let model = { R1746.id="m1746"; provider="prov1746"; api } in
  let reqh = R1746.request ~model:{model with api=R1746.with_base_url api "http://h"} ~prompt:"yo1746" in
  p1746 "route compile slash" (match R1746.compile reqh with Ok pr -> pr.url ^ " " ^ js1746 pr.body | Error e -> e.message);
  p1746 "route terminal ok" (match R1746.require_terminal ~route:"r1746"
      [Turn.Text_delta{id="1";text="only1746";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1746 "route terminal no finish" (match R1746.require_terminal ~route:"r1746"
      [Turn.Text_delta{id="1";text="hi1746";native=None}; Turn.Text_delta{id="2";text="more1746";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1746 "route stream empty" (match R1746.stream ~send:(fun ~url:_ ~body:_ -> "finish") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1746 "route generate finish2" (match R1746.generate ~send:(fun ~url:_ ~body:_ -> "x1746\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1746 = List.rev !collected1746 in
   let slice1746 a1746 b1746 =
     List.filteri (fun i1746 _ -> i1746 >= a1746 && i1746 < b1746) all1746
   in
   check "D1746 1 token sub sum"
     (slice1746 0 8 =
      [
        "0.";
        "-nan";
        "nan";
        "0.";
        "1.177";
        "0.";
        "1746.";
        "0.5" ])
   ;
   check "D1746 2 visible tool-result"
     (slice1746 8 16 =
      [
        "3492.";
        "1746.";
        "0.";
        "0.";
        "{\"type\":\"json\",\"value\":[]}";
        "{\"type\":\"json\",\"value\":{\"a1746\":true}}";
        "{\"type\":\"content\",\"value\":\"x1746\"}";
        "{\"type\":\"Error\",\"value\":1746}" ])
   ;
   check "D1746 3 is-value sanitize"
     (slice1746 16 24 =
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
   check "D1746 4 sanitize json allow repair"
     (slice1746 24 32 =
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
   check "D1746 5 repair parse-partial"
     (slice1746 32 40 =
      [
        "7931373436090078";
        "7f08";
        "e29d84";
        "\"\239\191\189b1746\"";
        "{\"\239\191\189k1746\":3492}";
        "{\"a\":[{\"b1746\":[{\"c1746\":\"1746\239\191\189\"}]}]}";
        "12 0 496 1746 384 0 0 10";
        "{\\\"j\\\":[1746,],}" ])
   ;
   check "D1746 6 parse-partial shapes"
     (slice1746 40 48 =
      [
        "{'k':3492}";
        "\\\"\\\\ud800\\\\udc00\\\"";
        "\\\"\\\\u1746x\\\"";
        "\\\"a\\\\fb\\\"";
        "[null,true,]";
        "Malformed:invalid number at position 0";
        "[1746,3492]";
        "{\"a\":1746}" ])
   ;
   check "D1746 7 parse-partial allow merge"
     (slice1746 48 56 =
      [
        "\"x1746\"";
        "[]";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "[]";
        "Malformed:invalid number at position 0";
        "1746" ])
   ;
   check "D1746 8 merge cost-matches"
     (slice1746 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"s1746\"";
        "[1746,3492]";
        "{}";
        "[1746e-999]";
        "[1746]";
        "\"s1746\"";
        "1746" ])
   ;
   check "D1746 9 cost-matches ops"
     (slice1746 64 72 =
      [
        "true";
        "[1746]";
        "Infinity";
        "-Infinity";
        "1746";
        "[1746]";
        "{\"a\":3492}";
        "{\"a\":[3492]}" ])
   ;
   check "D1746 10 override factor"
     (slice1746 72 80 =
      [
        "{\"a\":1746,\"b\":3492,\"c\":5238}";
        "{\"a\":1746}";
        "{\"a\":{\"b\":{\"d\":3492},\"c\":3492}}";
        "{\"a\":3492,\"when\":{\"x\":1746}}";
        "{\"a\":1746}";
        "true";
        "true";
        "None" ])
   ;
   check "D1746 11 factor estimate"
     (slice1746 80 88 =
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
   check "D1746 12 estimate facts trim encode"
     (slice1746 88 96 =
      [
        "false";
        "{\"price\":1746,\"overrides\":\"x1746\"}";
        "{\"price\":1746,\"overrides\":[1746]}";
        "{\"price\":5238,\"overrides\":[{\"price\":3492},{\"when\":{},\"price\":5238}],\"when\":{}}";
        "{\"price\":3492,\"overrides\":[{\"when\":{\"x\":{\"equals\":1746}},\"price\":3492},{\"price\":5238}],\"when\":{\"x\":{\"equals\":1746}}}";
        "1.";
        "3492.";
        "1." ])
   ;
   check "D1746 13 encode valid-url"
     (slice1746 96 104 =
      [
        "1.";
        "1746.";
        "1.";
        "1746.";
        "0.";
        "3492.";
        "0.";
        "1746." ])
   ;
   check "D1746 14 valid-url query endpoint"
     (slice1746 104 112 =
      [
        "0.";
        "3492.";
        "nan";
        "serviceTier=priority1746,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1746h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=3492.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1746/api";
        "" ])
   ;
   check "D1746 15 endpoint normalize"
     (slice1746 112 120 =
      [
        "a%2Fb%3Fc%23d";
        "~1746._-";
        "x%20y%25z1746";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1746 16 normalize fold"
     (slice1746 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p?x=1746#frag&z=";
        "http://h/p?b=v1746";
        "http://h/p?a=1746&b=3492";
        "http://h/p?a=1746&a=3492";
        "http://h/api/v1746" ])
   ;
   check "D1746 17 fold secret auth"
     (slice1746 128 136 =
      [
        "http://h/v1746/?a=1746&a=3492";
        "InvalidRequest: Invalid request URL: ";
        "user:[text:first1746] | assistant:[call:c1746/f1746] | tool:[res:c1746/f1746={\"type\":\"text\",\"value\":\"ok1746\"}]";
        "assistant:[call:1746/h1746] | tool:[res:1746/h1746={\"type\":\"text\",\"value\":\"ok1746\"}]";
        "assistant:[call:1746/f,call:3492/g] | tool:[res:1746/f={\"type\":\"text\",\"value\":\"a1746\"},res:3492/g={\"type\":\"text\",\"value\":\"dup1746\"}]";
        "developer:[text:dev1746]";
        "user:[file:{\"uri\":\"u1746.pdf\",\"mime\":\"application/pdf\"}]";
        "assistant:[call:1746/f] | tool:[res:1746/f={\"type\":\"text\",\"value\":\"x1746\"}]" ])
   ;
   check "D1746 18 auth headers api-key"
     (slice1746 136 144 =
      [
        "user:[text:mid1746] | tool:[res:1746/f={\"type\":\"text\",\"value\":\"x1746\"}]";
        "T:a1746b1746,R:r1746";
        "none";
        "Some:part1746";
        "t1746a,t1746a";
        "T:ghost1746";
        "T:fin1746b1746";
        "R:r1746" ])
   ;
   check "D1746 19 auth custom media kind"
     (slice1746 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1746";
        "X-A=1746,x-a=3492,x-c=5238";
        "X-B=3492";
        "Ok authorization=Bearer  ";
        "Ok =v1746";
        "Ok authorization=Bearer v1746";
        "Ok " ])
   ;
   check "D1746 20 media detect extension"
     (slice1746 152 160 =
      [
        "Ok authorization=Bearer env1746";
        "Err :Missing auth credential: ";
        "Ok a=1746,b=3492";
        "Ok b=1746";
        "Authentication:Missing auth credential: ";
        "Err K1746:K1746 is not set";
        "image,audio,video,document,document,image";
        "image/gif" ])
   ;
   check "D1746 21 media data-url base64"
     (slice1746 160 168 =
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
   check "D1746 22 base64 make inline"
     (slice1746 168 176 =
      [
        "none";
        "image/jpeg";
        "image/png";
        "image/jpeg|b64:/9j/1746";
        "audio/mpeg|b64:SUQz";
        "image/png|b64:QQ";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/png|b64:QQ==" ])
   ;
   check "D1746 23 inline source asset"
     (slice1746 176 184 =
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
   check "D1746 24 asset gateway resolve"
     (slice1746 184 192 =
      [
        "41";
        "eA==,eHk=,eHl6,//4=,MTc0Ng==";
        "application/octet-stream|url:https://h/x1746.png";
        "Invalid:Media data needs a mediaType because its type cannot be detected";
        "application/octet-stream|url:https://h/x1746.gif";
        "image/jpeg|/9g=|data:image/jpeg;base64,/9g=";
        "none";
        "true,true,false,false" ])
   ;
   check "D1746 25 resolve select cache"
     (slice1746 192 200 =
      [
        "{\"type\":\"bytes\",\"data\":\"\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/y1746.png\"}";
        "{\"type\":\"ref\",\"provider\":\"google\",\"id\":\"f1746\"}";
        "{\"source\":{\"type\":\"url\",\"url\":\"https://h/a1746.png\",\"mediaType\":\"image/png\"}}";
        "none";
        "None";
        "image/png|url:https://h/t1746.png";
        "all" ])
   ;
   check "D1746 26 cache manual breakpoints"
     (slice1746 200 208 =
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
   check "D1746 27 breakpoints places partial"
     (slice1746 208 216 =
      [
        "true false none";
        "tools[ns1746(1),b1746*] sys[text*] msgs[assistant:text,user:image*]";
        "tools[t1746*] sys[text] msgs[user:text*+text]";
        "tools[] sys[] msgs[]";
        "1 0 4";
        "{\"type\":\"ephemeral\"}";
        "none/none";
        "true" ])
   ;
   check "D1746 28 partial extraction"
     (slice1746 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"hi1746\"}";
        "";
        "none";
        "new1746";
        "old1746";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1746 29 extraction decode response"
     (slice1746 224 232 =
      [
        "/a/b/c1746|//";
        "{\"model\":\"m1746\",\"state\":\"input1746\",\"fields\":{\"h1746\":{\"type\":\"text\"},\"i1746\":{\"type\":\"list\"}}}";
        "ok";
        "true,true,true,true";
        "{\"value\":\"x1746\"}";
        "{\"value\":1746.5}";
        "{\"value\":\"2027-01-01\"}";
        "{\"value\":[1746]}" ])
   ;
   check "D1746 30 compaction encoding"
     (slice1746 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1746\"} usage=None/None/None";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1746/i1746";
        "none";
        "none" ])
   ;
   check "D1746 31 encoding route"
     (slice1746 240 248 =
      [
        "1/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: trigger1746";
        "Unknown compaction mechanism: auto1746";
        "gzip,zstd,none,none";
        "206";
        "content-type=application/json,content-encoding=gzip|26" ])
   ;
   check "D1746 32 route terminal stream"
     (slice1746 248 256 =
      [
        "18";
        "none";
        "none";
        "http://h/v1746/ {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "ok 1";
        "ok parts=1" ]))
  ;
  (* D1747 Provider_openai four-hundred-twelfth
     deep boundary remainder: rotation D1744
     Provider_openai four-hundred-eleventh/D1745
     Provider_gemini four-hundred-eleventh/D1746
     Ai_core four-hundred-twelfth, this
     Provider_openai four-hundred-twelfth, next
     D1748 Provider_gemini four-hundred-twelfth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1744-D1746 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004 lines with
     four hundred and eleven prior faces still has
     a full remainder (159/256 values differ
     from D1744 after rotation normalization,
     generic-numeric 137/256), so no fallback.
     Pins flipped spellings/shapes vs D1744 with
     1747/3494 values (gen1747 flips 255/255
     gen576 pairs forward a->b, same base
     direction as D1741, opposite D1744;
     no exception, tier missing measured
     forward-noexc 0,
     forward+single best 0 pair113,
     reverse-noexc 238,
     reverse+single best 237 pair0, unique
     no-exception zero tier forward,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new invalid escape,
     escapes only quote/backslash/n/r/t,
     see gen1747.py):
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
     (per-label detail in body1747.inc /
     labels1747.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module P1747 = Provider_openai in
  let js1747 = P1747.json_to_string in
  let obj1747 f1747 = Message.Object f1747 in
  let str1747 s1747 = Message.String s1747 in
  let so1747 = function None -> "None" | Some s1747 -> "Some " ^ s1747 in
  let fo1747 = function
    | None -> "None" | Some f1747 -> "Some " ^ string_of_float f1747 in
  let io1747 = function
    | None -> "None" | Some i1747 -> "Some " ^ string_of_int i1747 in
  let b1747 = string_of_bool in
  let req1747 ?(provider1747 = "openai") ?(base_url1747 = "")
      ?(model1747 = "m1747") msgs1747 =
    { (P1747.default_request ~provider:provider1747 ~model:model1747 msgs1747)
      with P1747.base_url = base_url1747 } in
  let err1747 (e1747 : P1747.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1747.problem e1747.message (io1747 e1747.status) (so1747 e1747.code)
      (so1747 e1747.body)
      (match e1747.http with
       | None -> "None"
       | Some h1747 ->
           h1747.Provider_error.url ^ "/" ^ string_of_int h1747.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1747, v1747) -> k1747 ^ "=" ^ v1747) h1747.headers))
      (io1747 e1747.retry_after_ms) (so1747 e1747.cause) in
  let usage1747 = function
    | None -> "None"
    | Some (u1747 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1747 u1747.inputTokens) (fo1747 u1747.outputTokens)
          (fo1747 u1747.nonCachedInputTokens) (fo1747 u1747.cacheReadInputTokens)
          (fo1747 u1747.cacheWriteInputTokens) (fo1747 u1747.reasoningTokens)
          (fo1747 u1747.totalTokens) (fo1747 u1747.cost_usd)
          (match u1747.cost_source with None -> "-" | Some s1747 -> s1747) in
  let ev1747 = function
    | Turn.Text_start t1747 -> "Text_start " ^ t1747.id
    | Turn.Text_delta t1747 -> "Text_delta " ^ t1747.id ^ " " ^ t1747.text
    | Turn.Text_end t1747 -> "Text_end " ^ t1747.id
    | Turn.Reasoning_start t1747 -> "Reasoning_start " ^ t1747.id
    | Turn.Reasoning_delta t1747 ->
        "Reasoning_delta " ^ t1747.id ^ " " ^ t1747.text
    | Turn.Reasoning_end t1747 -> "Reasoning_end " ^ t1747.id
    | Turn.Tool_input_start t1747 -> "Tool_input_start " ^ t1747.id ^ " " ^ t1747.name
    | Turn.Tool_input_delta t1747 ->
        "Tool_input_delta " ^ t1747.id ^ " " ^ t1747.name ^ " " ^ t1747.text
    | Turn.Tool_input_end t1747 -> "Tool_input_end " ^ t1747.id ^ " " ^ t1747.name
    | Turn.Tool_input_error t1747 ->
        "Tool_input_error " ^ t1747.id ^ " " ^ t1747.name ^ " raw=" ^ t1747.raw
    | Turn.Tool_call t1747 ->
        "Tool_call " ^ t1747.id ^ " " ^ t1747.name ^ " " ^ js1747 t1747.input
        ^ " pe=" ^ (match t1747.providerExecuted with
                    | None -> "-" | Some x1747 -> b1747 x1747)
        ^ " nat=" ^ (match t1747.native with
                     | None -> "-" | Some ns1747 -> js1747 (obj1747 ns1747))
    | Turn.Finish t1747 ->
        "Finish " ^ Turn.finish_reason_to_string t1747.finish.Turn.reason
        ^ " raw=" ^ Option.value t1747.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1747 t1747.usage
    | Turn.Raw r1747 -> "Raw " ^ js1747 r1747
    | _ -> "Other" in
  let evs1747 = function
    | Ok es1747 ->
        "Ok[" ^ string_of_int (List.length es1747) ^ "] "
        ^ String.concat " | " (List.map ev1747 es1747)
    | Error e1747 -> "Error " ^ err1747 e1747 in
  let seq1747 ?(require1747 = true) ?(raw1747 = false) payloads1747 =
    let parser1747 =
      P1747.create_parser ~require_finish_reason:require1747
        ~include_raw:raw1747 () in
    let steps1747 =
      List.map (fun p1747 -> evs1747 (P1747.step parser1747 p1747)) payloads1747 in
    String.concat " ;; " steps1747
    ^ " ;; finish: " ^ evs1747 (P1747.finish_events parser1747) in
  let sse1747 ?(require1747 = true) ?(raw1747 = false) body1747 =
    evs1747
      (P1747.parse_sse ~require_finish_reason:require1747 ~include_raw:raw1747
         body1747) in
  let expl1747 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1747 ->
        "targets[" ^ String.concat "," t1747.targets ^ "]cap="
        ^ io1747 t1747.max_breakpoints in
  let asset1747 source1747 mt1747 : Ai_core.Media.asset =
    { source = source1747; media_type = mt1747 } in
  let bytes1747 mt1747 data1747 =
    asset1747 (Ai_core.Media.Bytes { data = data1747; media_type = mt1747 }) mt1747 in
  let b64_1747 mt1747 data1747 =
    asset1747 (Ai_core.Media.Base64 { data = data1747; media_type = mt1747 }) mt1747 in
  let url1747 mt1747 u1747 =
    asset1747
      (Ai_core.Media.Url { url = u1747; media_type = Some mt1747; expires_at = None })
      mt1747 in
  let ref1747 mt1747 =
    asset1747
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1747 })
      mt1747 in
  let try1747 f1747 = try js1747 (f1747 ()) with Failure m1747 -> "Failure:" ^ m1747 in
  let text1747 t1747 = Ai_core.Content_part.Text t1747 in
  let med1747 ?filename1747 a1747 =
    Ai_core.Content_part.Media { asset = a1747; filename = filename1747; native = None } in
  let marker1747 = Some (obj1747 [ ("type", str1747 "ephemeral") ]) in
  let asst1747 ?(text1747 = "") ?reasoning1747 ?(parts1747 = []) ?(calls1747 = []) () =
    P1747.Assistant
      { text = text1747; reasoning = reasoning1747; reasoning_parts = parts1747;
        tool_calls = calls1747 } in
  let call1747 id1747 name1747 input1747 : P1747.tool_call =
    { id = id1747; name = name1747; input = input1747; native = None } in
  let tool1747 name1747 =
    P1747.make_tool ~name:name1747 ~description:"d" ~input_schema:(obj1747 []) () in
  let body1747 r1747 = try1747 (fun () -> P1747.body r1747) in
  let schema1747 =
    obj1747
      [ ("type", str1747 "object");
        ("properties", obj1747 [ ("input", obj1747 [ ("type", str1747 "string") ]) ]);
        ("required", Message.Array [ str1747 "input" ]) ] in
  let ff1747 name1747 =
    P1747.make_tool ~name:name1747 ~description:"d" ~input_schema:schema1747
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1747 r1747 = expl1747 (P1747.explicit_of_request r1747) in
  let fr1747 r1747 =
    match P1747.map_finish_reason r1747 with
    | Ok f1747 -> Turn.finish_reason_to_string f1747
    | Error e1747 -> "Error:" ^ e1747.problem ^ ":" ^ e1747.message in
   let collected1747 = ref [] in
   let p1747 _label1747 value1747 = collected1747 := value1747 :: !collected1747 in
  (
  p1747 "consts rev" (P1747.path ^ "|" ^ P1747.default_base_url ^ "|" ^ P1747.adapter);
  p1747 "body empty model slash" (body1747 (req1747 ~model1747:"1747@Model:1747;z=3494" []));
  p1747 "js float 0" (js1747 (Message.Float (1747.375)));
  p1747 "js float 1" (js1747 (Message.Float (-1.747)));
  p1747 "js float 2" (js1747 (Message.Float (17.47e11)));
  p1747 "js float 3" (js1747 (Message.Float (-3.494e14)));
  p1747 "js float 4" (js1747 (Message.Float (1747.3494)));
  p1747 "js float 5" (js1747 (Message.Float (2e-323)));
  p1747 "js float 6" (js1747 (Message.Float (17.47e-308)));
  p1747 "js float 7" (js1747 (Message.Float (2.2250738585072014e-308)));
  p1747 "mj '00'" (js1747 (P1747.message_of_json (Json.Number "174700")));
  p1747 "mj '-00'" (js1747 (P1747.message_of_json (Json.Number "+1747.5")));
  p1747 "mj '+2'" (js1747 (P1747.message_of_json (Json.Number "1747E3")));
  p1747 "mj '007'" (js1747 (P1747.message_of_json (Json.Number "1747_000_1747")));
  p1747 "mj '2.'" (js1747 (P1747.message_of_json (Json.Number "1747.e2")));
  p1747 "mj '.25'" (js1747 (P1747.message_of_json (Json.Number "-.1747")));
  p1747 "mj '2e'" (js1747 (P1747.message_of_json (Json.Number "1747e")));
  p1747 "mj '2e-'" (js1747 (P1747.message_of_json (Json.Number "1747e+")));
  p1747 "mj '0x1f'" (js1747 (P1747.message_of_json (Json.Number "0b101")));
  p1747 "mj '2_000'" (js1747 (P1747.message_of_json (Json.Number "1747_")));
  p1747 "jom 0.2" (Json.to_string (P1747.json_of_message (Message.Float (0.))));
  p1747 "jom 2e6" (Json.to_string (P1747.json_of_message (Message.Float (-17.47e5))));
  p1747 "jom 2e7" (Json.to_string (P1747.json_of_message (Message.Float (17.47e-7))));
  p1747 "jom -2e-7" (Json.to_string (P1747.json_of_message (Message.Float (2.718281828459045))));
  p1747 "jom 5.49174713494174723" (Json.to_string (P1747.json_of_message (Message.Float (nan))));
  p1747 "jom nan" (Json.to_string (P1747.json_of_message (Message.Float (neg_infinity))));
  p1747 "jom infinity" (Json.to_string (P1747.json_of_message (Message.Float (1747.1747))));
  p1747 "jom neg_infinity" (Json.to_string (P1747.json_of_message (Message.Float (-174717471747174717471747.))));
  p1747 "field shape" (js1747 (obj1747 (P1747.opt_field "aa1747" (Some Message.Null) [("bb1747", Message.Int 1747)])));
  p1747 "field shape" (io1747 (P1747.int_field "nn1747" (obj1747 [("nn1747", Message.Bool false)])));
  p1747 "native header" ((match P1747.native_header (Some [("a", obj1747 [("header", Message.Array [])])]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "native header" ((match P1747.native_header (Some [("a", str1747 "header")]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "native header" ((match P1747.native_header (Some [("a", obj1747 [("header", Message.Int 3494)]); ("b", obj1747 [("header", Message.Array [str1747 "h1747"])])]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "native header" ((match P1747.native_header (Some [("a", obj1747 [("Header", str1747 "cap1747")])]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "native header" ((match P1747.native_header (Some [("a", obj1747 [("header", obj1747 [("z1747", str1747 "nested1747")])])]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "native header" ((match P1747.native_header (Some [("k1747", obj1747 [("header", obj1747 [])])]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "native header" ((match P1747.native_header (Some [("a", obj1747 [("header", Message.Null); ("header", str1747 "second1747")])]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "native header" ((match P1747.native_header (Some [("header", obj1747 [("header", str1747 "deep1747")])]) with None -> "None" | Some j1747 -> Json.to_string j1747));
  p1747 "audio audio/aac1747" (P1747.audio_format "audio/opus1747");
  p1747 "audio audio/x-aac1747" (P1747.audio_format "audio/x-opus1747");
  p1747 "audio audio/xx-aac1747" (P1747.audio_format "audio/vnd.opus1747");
  p1747 "audio audio/X-AAC1747" (P1747.audio_format "Audio/Opus1747");
  p1747 "audio aac" (P1747.audio_format "opus");
  p1747 "audio x-flac" (P1747.audio_format "x-opus");
  p1747 "audio audio/vnd.wave;codecs=1747" (P1747.audio_format "audio/ogg; codecs=1747");
  p1747 "audio audio/" (P1747.audio_format "audio1747");
  p1747 "audio /" (P1747.audio_format "1747/");
  p1747 "audio " (P1747.audio_format " ");
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (bytes1747 "image/jxl1747" "zz1747") None));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (b64_1747 "image/bmp1747" "Qk0=") (Some "x1747.bmp")));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (url1747 "video/webm1747" "http://v1747") None));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (bytes1747 "video/mov1747" "zz1747") None));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (ref1747 "audio/mpeg1747") None));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (ref1747 "image/gif1747") (Some "n1747.gif")));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (bytes1747 "text/csv1747" "a,1747") None));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (url1747 "audio/mpeg" "http://j1747") None));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (bytes1747 "audio/aac1747" "zz1747") (Some "a1747.aac")));
  p1747 "media" (try1747 (fun () -> P1747.lower_media_part (b64_1747 "audio/opus1747" "T2dn") None));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content None [text1747 "a1747"; text1747 "b1747"]));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content marker1747 [text1747 "m1747"; med1747 (bytes1747 "image/png" "zz")]));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content None [med1747 (url1747 "image/png" "http://i"); med1747 (url1747 "image/jpeg" "http://j")]));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content marker1747 []));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content None [text1747 ""]));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content None [med1747 (url1747 "image/png" "http://i"); text1747 "after1747"]));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content marker1747 [text1747 "x1747"]));
  p1747 "luc" (try1747 (fun () -> P1747.lower_user_content (Some (obj1747 [("type", str1747 "ephemeral"); ("ttl", str1747 "1747")])) [text1747 "b1747"]));
  p1747 "wrap lower" (P1747.wrap_system_update "&1747;");
  p1747 "wrap lower" (P1747.wrap_system_update "\"1747\" & 'x'");
  p1747 "wrap lower" (P1747.wrap_system_update "&quot;1747&quot;");
  p1747 "wrap lower" (try1747 (fun () -> P1747.lower_message (P1747.System "\r1747")));
  p1747 "wrap lower" (try1747 (fun () -> P1747.lower_message (P1747.User "\t u1747 \n")));
  p1747 "wrap lower" (try1747 (fun () -> P1747.lower_message (P1747.System_update "  ")));
  p1747 "wrap lower" (try1747 (fun () -> P1747.lower_message ~groq:true (P1747.System_update "x1747")));
  p1747 "wrap lower" (try1747 (fun () -> P1747.lower_message (P1747.User_content [])));
  p1747 "wrap lower" (try1747 (fun () -> P1747.lower_message (P1747.User_content [text1747 "h1747"; text1747 "i1747"])));
  p1747 "wrap lower" (try1747 (fun () -> P1747.lower_message ~custom:(P1747.custom_tools [ff1747 "f1747"] ["grammar1747"]) (P1747.User "u1747")));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message (asst1747 ~text1747:"a1747" ~reasoning1747:"r1747" ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message (asst1747 ~reasoning1747:"" ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message ~groq:true (asst1747 ~reasoning1747:"r1747" ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message (asst1747 ~calls1747:[call1747 "1747" "f1747" (Message.Array [Message.Int 1747])] ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message (asst1747 ~text1747:"t" ~calls1747:[call1747 "1" "f" (obj1747 [("n1747", str1747 "v1747")])] ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message (asst1747 ~calls1747:[call1747 "1" "f" (Message.Float 17.47); call1747 "22" "g" (Message.Bool false)] ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message ~custom:(P1747.custom_tools [ff1747 "f1747"] ["text"]) (asst1747 ~calls1747:[call1747 "1" "f" (obj1747 [("input", str1747 "hi1747")])] ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message ~custom:(P1747.custom_tools [ff1747 "f1747"] ["text"]) (asst1747 ~calls1747:[call1747 "1" "f" (obj1747 [("input", Message.Null)])] ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message ~custom:(P1747.custom_tools [ff1747 "f1747"] ["text"]) (asst1747 ~calls1747:[call1747 "1" "g" (obj1747 [("input", obj1747 [])])] ())));
  p1747 "assistant" (try1747 (fun () -> P1747.lower_message (asst1747 ~parts1747:[("p1747", None); ("q1747", Some [("openai", obj1747 [("k1747", str1747 "v1747")])])] ~text1747:"t1747" ())));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Tool_result {id="x1747"; content="r1747"})));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Tool_result {id=" "; content=" "})));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Tool_result_content {id="1"; content=[med1747 (url1747 "image/png" "http://i"); text1747 "cap1747 tail"]})));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Tool_result_content {id="1"; content=[text1747 "only1747"]})));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Assistant_content [])));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Assistant_content [text1747 "a1747"; med1747 (url1747 "image/png" "http://i")])));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Assistant_compaction {provider="r1747"; id=None; encrypted=Some "e1747"; text=None})));
  p1747 "toolcontent" (try1747 (fun () -> P1747.lower_message (P1747.Effort_update (Some "low1747"))));
  p1747 "cached" (try1747 (fun () -> P1747.lower_message_cached marker1747 (P1747.System "s1747")));
  p1747 "cached" (try1747 (fun () -> P1747.lower_message_cached None (P1747.User_content [text1747 "c1747"])));
  p1747 "cached" (try1747 (fun () -> P1747.lower_message_cached marker1747 (P1747.User "u1747")));
  p1747 "cached" (try1747 (fun () -> P1747.lower_message_cached marker1747 (P1747.User_content [text1747 "a1747"; text1747 "b1747"])));
  p1747 "cached" (try1747 (fun () -> P1747.lower_message_cached marker1747 (asst1747 ~text1747:"t1747" ~reasoning1747:"r1747" ())));
  p1747 "cached" (try1747 (fun () -> P1747.lower_message_cached marker1747 (P1747.Tool_result {id="1"; content="r1747"})));
  p1747 "cached" (js1747 (Message.Array (P1747.lower_messages_cached marker1747 (P1747.User "u1747"))));
  p1747 "cached" (js1747 (Message.Array (P1747.lower_messages_cached None (P1747.Tool_result_content {id="1"; content=[text1747 "a1747"; text1747 "b1747"]}))));
  p1747 "cached" (js1747 (Message.Array (P1747.lower_messages_cached None (P1747.User_content [med1747 (url1747 "image/png" "http://i")]))));
  p1747 "cached" (try1747 (fun () -> P1747.lower_message_cached marker1747 (P1747.System_update "x1747")));
  p1747 "has tool" (b1747 (P1747.has_tool_history [P1747.Tool_result {id="1"; content="r1747"}]));
  p1747 "has tool" (b1747 (P1747.has_tool_history [asst1747 ~calls1747:[call1747 "1" "f1747" (obj1747 [])] ()]));
  p1747 "has tool" (b1747 (P1747.has_tool_history [P1747.System_update "x1747"]));
  p1747 "has tool" (b1747 (P1747.has_tool_history [P1747.Assistant_content [med1747 (url1747 "image/png" "http://i")]]));
  p1747 "has tool" (b1747 (P1747.has_tool_history [asst1747 ~parts1747:[("p1747", None)] ()]));
  p1747 "has tool" (b1747 (P1747.has_tool_history [P1747.User "u1747"; P1747.Tool_result_content {id="1"; content=[text1747 "r1747"]}]));
  p1747 "contains" (b1747 (P1747.contains_sub "17475" "55"));
  p1747 "contains" (b1747 (P1747.contains_sub "abc" "c1747"));
  p1747 "contains" (b1747 (P1747.contains_sub "" "1747"));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"groq1747" ~base_url1747:"" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"groq1747" ~base_url1747:"" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"groq1747" ~base_url1747:"" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"openrouter1747" ~base_url1747:"" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"openrouter1747" ~base_url1747:"" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"openrouter1747" ~base_url1747:"" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"together1747" ~base_url1747:"" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"together1747" ~base_url1747:"" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"together1747" ~base_url1747:"" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"fireworks1747" ~base_url1747:"" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"fireworks1747" ~base_url1747:"" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"fireworks1747" ~base_url1747:"" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"cerebras1747" ~base_url1747:"" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"cerebras1747" ~base_url1747:"" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"cerebras1747" ~base_url1747:"" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"xai1747" ~base_url1747:"" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"xai1747" ~base_url1747:"" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"xai1747" ~base_url1747:"" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"perplexity1747" ~base_url1747:"" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"perplexity1747" ~base_url1747:"" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"perplexity1747" ~base_url1747:"" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"x" ~base_url1747:"https://api.z.ai/api/paas/v4" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"x" ~base_url1747:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"x" ~base_url1747:"https://api.deepseek.com/v1" [])));
  p1747 "detect" (P1747.max_tokens_field (req1747 ~provider1747:"x" ~base_url1747:"https://api.moonshot.cn/v1" []) ^ "/" ^ b1747 (P1747.supports_store (req1747 ~provider1747:"x" ~base_url1747:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1747 (P1747.supports_strict_mode (req1747 ~provider1747:"x" ~base_url1747:"https://api.z.ai/api/paas/v4" [])));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"openai" ~base_url1747:"" ~model1747:"gpt-1747" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"digitalocean" ~base_url1747:"" ~model1747:"m1747" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"openrouter" ~base_url1747:"" ~model1747:"anthropic/claude-1747" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"openrouter" ~base_url1747:"" ~model1747:"openai/gpt-1747-mini" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"alibaba" ~base_url1747:"" ~model1747:"qwen3-1747-max" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"alibaba" ~base_url1747:"" ~model1747:"qwq-1747" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"alibaba" ~base_url1747:"" ~model1747:"glm-1747" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"x" ~base_url1747:"https://openrouter.ai/api/v1" ~model1747:"google/gemini-1747" []));
  p1747 "explicit" (show_expl1747 (req1747 ~provider1747:"x" ~base_url1747:"https://inference.do-ai.run/v1" ~model1747:"claude1747" []));
  p1747 "split" ((let (s1747,o1747,r1747)=P1747.split_system [P1747.System "a1747"] in String.concat "+" s1747 ^ "@" ^ string_of_int o1747 ^ "/" ^ string_of_int (List.length r1747)));
  p1747 "split" ((let (s1747,o1747,r1747)=P1747.split_system [P1747.System_update "x1747"; P1747.System "a1747"; P1747.User "u"] in String.concat "+" s1747 ^ "@" ^ string_of_int o1747 ^ "/" ^ string_of_int (List.length r1747)));
  p1747 "split" ((let (s1747,o1747,r1747)=P1747.split_system [P1747.User "u"; P1747.System_update "x1747"] in String.concat "+" s1747 ^ "@" ^ string_of_int o1747 ^ "/" ^ string_of_int (List.length r1747)));
  p1747 "split" ((let (s1747,o1747,r1747)=P1747.split_system [P1747.System ""; P1747.User "u"; P1747.System "d1747"] in String.concat "+" s1747 ^ "@" ^ string_of_int o1747 ^ "/" ^ string_of_int (List.length r1747)));
  p1747 "abstract" ((let a1747=P1747.abstract_message (P1747.System "s1747") in a1747.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1747 -> pt1747.Ai_core.Cache_policy.kind) a1747.content)));
  p1747 "abstract" ((let a1747=P1747.abstract_message (P1747.User "u1747") in a1747.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1747 -> pt1747.Ai_core.Cache_policy.kind) a1747.content)));
  p1747 "abstract" ((let a1747=P1747.abstract_message (P1747.Tool_result {id="1"; content="r1747"}) in a1747.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1747 -> pt1747.Ai_core.Cache_policy.kind) a1747.content)));
  p1747 "abstract" ((let a1747=P1747.abstract_message (P1747.Assistant_content [text1747 "a1747"]) in a1747.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1747 -> pt1747.Ai_core.Cache_policy.kind) a1747.content)));
  p1747 "abstract" ((let a1747=P1747.abstract_message (P1747.Effort_update None) in a1747.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1747 -> pt1747.Ai_core.Cache_policy.kind) a1747.content)));
  p1747 "cache" ((let (mm1747,tm1747)=P1747.cache_markers (req1747 [P1747.User "u1747"]) in string_of_int (List.length mm1747) ^ "/" ^ string_of_int (List.length tm1747)));
  p1747 "cache" ((let (mm1747,tm1747)=P1747.cache_markers { (req1747 ~provider1747:"openrouter" [P1747.System "s"; P1747.User "u"]) with P1747.tools=[tool1747 "f1747"] } in String.concat "," (List.map (fun (i1747,m1747)->string_of_int i1747 ^ "=" ^ (match m1747 with None->"-"|Some v1747->js1747 v1747)) mm1747) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1747->js1747 v1747) tm1747)));
  p1747 "cache" ((let p1747=P1747.cache_placement { (req1747 ~provider1747:"digitalocean" [P1747.System "s"; P1747.User "u"]) with P1747.tools=[tool1747 "f1747"; tool1747 "g1747"] } in string_of_int (List.length p1747.system_hints) ^ "/" ^ string_of_int (List.length p1747.message_hints) ^ "/" ^ string_of_int (List.length p1747.tool_hints)));
  p1747 "cache" (body1747 { (req1747 ~provider1747:"openrouter" [P1747.System "s"; P1747.User "u"]) with P1747.tools=[tool1747 "f1747"] });
  p1747 "cache" (body1747 { (req1747 [P1747.System "s"; P1747.User "u"]) with P1747.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some true });
  p1747 "cache" (body1747 { (req1747 [P1747.System "s"; P1747.User "u"]) with P1747.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=None });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.max_tokens=Some 1747 });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.temperature=Some 1.747 });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.top_p=Some 1.747; frequency_penalty=Some 1.747; presence_penalty=Some (-1.747) });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.seed=Some 1747; stop=Some ["b1747"] });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.reasoning_effort=Some "low1747" });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.store=Some true });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.parallel_tool_calls=Some false });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.metadata=Some [("k1747","v1747")]; safety_identifier=Some "s1747"; prompt_cache_key=Some "k1747"; service_tier=Some "default1747"; verbosity=Some "low1747" });
  p1747 "body opts" (body1747 { (req1747 [P1747.User "u"]) with P1747.stream_usage=true });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[tool1747 "f1747"] });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[tool1747 "f1747"; tool1747 "g1747"]; tool_choice=Some P1747.Auto });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[tool1747 "f1747"; tool1747 "g1747"]; tool_choice=Some P1747.Required });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[tool1747 "f1747"]; tool_choice=Some P1747.None_choice });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[tool1747 "f1747"]; tool_choice=Some (P1747.Function "g1747") });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tool_choice=Some P1747.Auto });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tool_choice=Some P1747.None_choice });
  p1747 "body tools" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[P1747.make_tool ~name:"" ~description:"" ~input_schema:Message.Null ()] });
  p1747 "body tools" (body1747 { (req1747 ~provider1747:"groq" [P1747.User "u"]) with P1747.groq=true; tools=[tool1747 "f1747"] });
  p1747 "body msgs" (body1747 (req1747 [P1747.System "s1747"; P1747.User "u1747"; asst1747 ~text1747:"a1747" (); P1747.User "v1747"]));
  p1747 "body msgs" (body1747 (req1747 [P1747.User "u"; P1747.System_update "x1747"; P1747.User "v1747"]));
  p1747 "body msgs" (body1747 (req1747 [P1747.System "s1747"; P1747.System_update "x1747"; P1747.User "u"]));
  p1747 "body msgs" (body1747 (req1747 [P1747.System ""; P1747.System "s1747"; P1747.User "u"]));
  p1747 "body msgs" (body1747 { (req1747 [P1747.User "u"]) with P1747.groq=true; reasoning_format=Some "raw"; include_reasoning=Some false; user=Some "u1747" });
  p1747 "body msgs" (body1747 { (req1747 ~model1747:"gpt-oss-1747b" [P1747.User "u"]) with P1747.groq=true });
  p1747 "body msgs" (body1747 { (req1747 [asst1747 ~text1747:"t1747" ~reasoning1747:"r1747" ()]) with P1747.groq=true });
  p1747 "body msgs" (body1747 (req1747 [P1747.Tool_result {id="1"; content="r1747"}; P1747.User "u1747"]));
  p1747 "classify" (err1747 (P1747.classify ~message:"m1747" ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"" ~status:1747 ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"Rate limit exceeded1747" ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"insufficient quota1747" ~status:402 ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"m" ~status:1747 ~code:"invalid api key1747" ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"m" ~status:1747 ~code:"model not found1747" ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"m" ~status:1747 ~retry_after_ms:1747 ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"m" ~status:1747 ~headers:[("retry-after","1747")] ~url:"https://api.openai.com/v1747" ()));
  p1747 "classify" (err1747 (P1747.classify ~message:"Context length exceeded1747" ~status:1747 ()));
  p1747 "http ci" (err1747 (P1747.with_http (P1747.classify ~message:"m1747" ()) ~url:"https://c1747" ~status:1747 ~headers:[]));
  p1747 "http ci" (err1747 (P1747.with_http (P1747.classify ~message:"m1747b" ~status:1747 ()) ~url:"https://d1747" ~status:(-1747) ~headers:[("Z1747","w")]));
  p1747 "http ci" (b1747 (P1747.contains_ci "World1747" "ORL"));
  p1747 "http ci" (b1747 (P1747.contains_ci "World1747" "orld1747 "));
  p1747 "http ci" (b1747 (P1747.contains_ci "" "a"));
  p1747 "http ci" (b1747 (P1747.contains_ci "xyz1747" ""));
  p1747 "finish stop" (fr1747 "STOP");
  p1747 "finish length" (fr1747 "Length");
  p1747 "finish tool_calls" (fr1747 "tool-calls");
  p1747 "finish content_filter" (fr1747 "content-filter");
  p1747 "finish function_call" (fr1747 "function-call");
  p1747 "finish eos" (fr1747 "EOS");
  p1747 "finish end_turn" (fr1747 "end-turn");
  p1747 "finish max_tokens" (fr1747 "max-tokens");
  p1747 "finish refusal" (fr1747 "Refusal");
  p1747 "usage" (fo1747 (P1747.sum_tokens [Some 1747.; Some 17.47]));
  p1747 "usage" (fo1747 (P1747.sum_tokens [Some (-1747.); Some 1747.]));
  p1747 "usage" (usage1747 (P1747.map_usage None));
  p1747 "usage" (usage1747 (P1747.map_usage (Some (obj1747 []))));
  p1747 "usage" (usage1747 (P1747.map_usage (Some (obj1747 [("prompt_tokens",Message.Int 1747);("completion_tokens",Message.Int 1747);("total_tokens",Message.Int 3494)]))));
  p1747 "usage" (usage1747 (P1747.map_usage (Some (obj1747 [("prompt_tokens",Message.Int 1747);("prompt_tokens_details",obj1747 [("cached_tokens",Message.Int 1747)])]))));
  p1747 "usage" (usage1747 (P1747.map_usage (Some (obj1747 [("completion_tokens",Message.Int 1747);("completion_tokens_details",obj1747 [("reasoning_tokens",Message.Int 1747)])]))));
  p1747 "usage" (usage1747 (P1747.map_usage (Some (obj1747 [("prompt_tokens",Message.Float 1747.9);("completion_tokens",str1747 "1747")]))));
  p1747 "usage" (usage1747 (P1747.map_usage (Some (obj1747 [("cost",Message.Float 1.747)]))));
  p1747 "reasoning" ((match P1747.reasoning_delta (obj1747 [("reasoning_content",str1747 "r1747")]) with None->"None"|Some (k1747,t1747)->k1747^"="^t1747));
  p1747 "reasoning" ((match P1747.reasoning_delta (obj1747 [("reasoning",str1747 "r1747")]) with None->"None"|Some (k1747,t1747)->k1747^"="^t1747));
  p1747 "reasoning" ((match P1747.reasoning_delta (obj1747 [("reasoning_text",str1747 "r1747b");("reasoning",str1747 "r1747")]) with None->"None"|Some (k1747,t1747)->k1747^"="^t1747));
  p1747 "reasoning" ((match P1747.reasoning_delta (obj1747 []) with None->"None"|Some (k1747,t1747)->k1747^"="^t1747));
  p1747 "reasoning" (so1747 (P1747.reasoning_detail_text (obj1747 [("reasoning_details",Message.Array [obj1747 [("type",str1747 "reasoning.text");("text",str1747 "T1747")]])]) ~hide_summary:false));
  p1747 "reasoning" (so1747 (P1747.reasoning_detail_text (obj1747 [("reasoning_details",Message.Array [obj1747 [("type",str1747 "summary");("summary",str1747 "S1747")]])]) ~hide_summary:true));
  p1747 "reasoning" (so1747 (P1747.reasoning_detail_text (obj1747 [("reasoning_details",str1747 "x1747")]) ~hide_summary:false));
  p1747 "reasoning" (so1747 (P1747.reasoning_detail_text (obj1747 [("reasoning_details",Message.Array [obj1747 [("type",str1747 "other1747")]])]) ~hide_summary:false));
  p1747 "step" (seq1747 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"e1747\",\"function\":{\"name\":\"g1747\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1747 "step" (seq1747 ["{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1747 "step" (seq1747 ["{\"choices\":[{\"delta\":{\"refusal\":\"no1747\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1747 "step" (seq1747 ["{\"error\":{\"message\":\"boom1747\",\"code\":\"c1747\"}}"]);
  p1747 "step" (seq1747 ["garbage1747"; "{\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1747 "step" (seq1747 ["{\"choices\":[{\"delta\":{\"content\":1747},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1747 "step" (seq1747 ["{\"choices\":null}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1747 "step" (seq1747 ["{\"choices\":[{\"delta\":null,\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1747 "step" (seq1747 ["{\"choices\":[{\"delta\":{\"content\":\"a1747\",\"reasoning_content\":\"r1747\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1747 "step usage" (seq1747 ["{\"usage\":{\"prompt_tokens\":1747,\"prompt_tokens_details\":{\"cached_tokens\":1747}}}"; "[DONE]"]);
  p1747 "step usage" (seq1747 ["{\"choices\":[{\"delta\":{\"content\":\"a1747\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":3494}}"; "[DONE]"]);
  p1747 "step usage" (seq1747 ~raw1747:true ["{\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1747 "step usage" (seq1747 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1747\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1747 "step usage" (seq1747 ["{\"choices\":[{\"delta\":{\"content\":\"x1747\"},\"finish_reason\":\"eos1747\"}]}"; "[DONE]"]);
  p1747 "step usage" (seq1747 ["{\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":17.47}}"; "[DONE]"]);
  p1747 "step tools" (seq1747 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"d1747\",\"function\":{\"name\":\"g1747\",\"arguments\":\"{\\\"y\\\":1747}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1747 "step tools" (seq1747 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1747\",\"function\":{\"name\":\"f1747\",\"arguments\":\"{\\\"x1747\\\":\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1747\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1747 "step tools" (seq1747 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1747\",\"function\":{\"name\":\"f1747\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1747\",\"function\":{\"name\":\"f1747\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1747 "step tools" (seq1747 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1747\",\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1747 "step tools" (seq1747 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":1747,\"function\":{\"name\":\"f1747\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1747 "step tools" (seq1747 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1747\",\"function\":{\"name\":\"f1747\",\"arguments\":\"not json1747\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1747 "sse" (sse1747 "id: 1747\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1747 "sse" (sse1747 "retry: 1747\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1747\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1747 "sse" (sse1747 "data: [DONE] \n\n");
  p1747 "sse" (sse1747 "");
  p1747 "sse" (sse1747 ~require1747:false "data: {\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"length\"}]}\n\n");
  p1747 "sse" (sse1747 "event: error1747\ndata: {\"error\":{\"message\":\"boom1747\"}}\n\n");
  p1747 "sse" (sse1747 "data: {\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]");
  p1747 "sse" (sse1747 "data: {\"choices\":[{\"delta\":{\"content\":\"a1747\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1747 "custom" (String.concat "," (List.map fst (P1747.custom_tools [ff1747 "f1747"] ["text"; "grammar1747"])));
  p1747 "custom" (String.concat "," (List.map fst (P1747.custom_tools [ff1747 "f1747"; ff1747 "g1747"] ["text"])));
  p1747 "custom" (String.concat "," (List.map fst (P1747.custom_tools [ff1747 "f1747"] [])));
  p1747 "custom" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[ff1747 "f1747"]; freeform_formats=["grammar1747"; "text"] });
  p1747 "custom" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[tool1747 "g1747"; ff1747 "f1747"]; freeform_formats=["text"] });
  p1747 "custom" (body1747 { (req1747 [P1747.User "u"; asst1747 ~calls1747:[call1747 "c1" "f1747" (obj1747 [("input",str1747 "hi1747")])] ()]) with P1747.tools=[ff1747 "f1747"]; freeform_formats=["text"] });
  p1747 "tail" (body1747 (req1747 ~provider1747:"openrouter" ~base_url1747:"https://example.org/v1747" ~model1747:"org1747/m1747" [P1747.User "u"]));
  p1747 "tail" (js1747 (Message.Array [Message.Array [Message.Int 1747]; Message.Null; str1747 "y1747"]));
  p1747 "tail" (seq1747 ["{\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late1747\"}}"]);
  p1747 "tail" (usage1747 (P1747.map_usage (Some (obj1747 [("cost",Message.Float 1.747);("prompt_tokens",Message.Int 3494)]))));
  p1747 "tail" (fr1747 "length1747");
  p1747 "tail" (P1747.audio_format "audio/ogg; codecs=opus1747");
  p1747 "tail" (try1747 (fun () -> P1747.lower_message (P1747.User_content [med1747 (url1747 "image/png" "http://i"); text1747 "cap1747"])));
  p1747 "tail" (body1747 { (req1747 [P1747.User "u"]) with P1747.tools=[tool1747 "f1747"]; parallel_tool_calls=Some false; tool_choice=Some P1747.None_choice })
   );
   let all1747 = List.rev !collected1747 in
   let slice1747 a1747 b1747 =
     List.filteri (fun i1747 _ -> i1747 >= a1747 && i1747 < b1747) all1747
   in
   check "D1747 1 consts rev"
     (slice1747 0 8 =
      [
        "/chat/completions|https://api.openai.com/v1|openai-chat";
        "{\"model\":\"1747@Model:1747;z=3494\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1747.38";
        "-1.747";
        "1747000000000.0";
        "-349400000000000.0";
        "1747.35";
        "1.97626e-323" ])
   ;
   check "D1747 2 js float 6"
     (slice1747 8 16 =
      [
        "1.747e-307";
        "2.22507e-308";
        "174700";
        "1747.5";
        "1747000.0";
        "17470001747";
        "174700.0";
        "-0.1747" ])
   ;
   check "D1747 3 mj '2e'"
     (slice1747 16 24 =
      [
        "0.0";
        "0.0";
        "5";
        "1747";
        "0";
        "-1.747e+06";
        "1.747e-06";
        "2.71828" ])
   ;
   check "D1747 4 jom 5.49174713494174723"
     (slice1747 24 32 =
      [
        "nan";
        "-inf";
        "1747.17";
        "-1.74717e+23";
        "{\"bb1747\":1747,\"aa1747\":null}";
        "None";
        "None";
        "None" ])
   ;
   check "D1747 5 native header"
     (slice1747 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "None";
        "\"deep1747\"";
        "opus1747";
        "opus1747" ])
   ;
   check "D1747 6 audio audio/xx-aac1747"
     (slice1747 40 48 =
      [
        "vnd.opus1747";
        "Opus1747";
        "opus";
        "opus";
        "ogg; codecs=1747";
        "audio1747";
        "";
        " " ])
   ;
   check "D1747 7 media"
     (slice1747 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jxl1747;base64,enoxNzQ3\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/bmp1747;base64,Qk0=\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1747\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/mov1747;base64,enoxNzQ3\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/csv1747";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1747 8 media"
     (slice1747 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxNzQ3\",\"format\":\"aac1747\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"T2dn\",\"format\":\"opus1747\"}}";
        "\"a1747b1747\"";
        "[{\"type\":\"text\",\"text\":\"m1747\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}}]";
        "[]";
        "\"\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"after1747\"}]" ])
   ;
   check "D1747 9 luc"
     (slice1747 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"x1747\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"text\",\"text\":\"b1747\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":\"1747\"}}]";
        "<system-update>\010&amp;1747;\010</system-update>";
        "<system-update>\010\"1747\" &amp; 'x'\010</system-update>";
        "<system-update>\010&amp;quot;1747&amp;quot;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\r1747\"}";
        "{\"role\":\"user\",\"content\":\"\\t u1747 \\n\"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n  \\n</system-update>\"}" ])
   ;
   check "D1747 10 wrap lower"
     (slice1747 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1747\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1747i1747\"}";
        "{\"role\":\"user\",\"content\":\"u1747\"}";
        "{\"role\":\"assistant\",\"content\":\"a1747\",\"reasoning_content\":\"r1747\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1747\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1747\",\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"arguments\":\"[1747]\"}}]}" ])
   ;
   check "D1747 11 assistant"
     (slice1747 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"n1747\\\":\\\"v1747\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"17.47\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"false\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"hi1747\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":null}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":{}}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1747\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"x1747\",\"content\":\"r1747\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\" \",\"content\":\" \"}" ])
   ;
   check "D1747 12 toolcontent"
     (slice1747 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1747 tail\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1747\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":[{\"type\":\"text\",\"text\":\"s1747\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":\"c1747\"}" ])
   ;
   check "D1747 13 cached"
     (slice1747 96 104 =
      [
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1747\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"a1747\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"b1747\"}]}";
        "{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"t1747\",\"cache_control\":{\"type\":\"ephemeral\"}}],\"reasoning_content\":\"r1747\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"r1747\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1747\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"a1747\\nb1747\"}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"<system-update>\\nx1747\\n</system-update>\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1747 14 has tool"
     (slice1747 104 112 =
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
   check "D1747 15 contains"
     (slice1747 112 120 =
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
   check "D1747 16 detect"
     (slice1747 120 128 =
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
   check "D1747 17 explicit"
     (slice1747 128 136 =
      [
        "none";
        "none";
        "all";
        "a1747@1/0";
        "@0/3";
        "@0/2";
        "@1/2";
        "system:text" ])
   ;
   check "D1747 18 abstract"
     (slice1747 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-";
        "1/1/1";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1747 19 cache"
     (slice1747 144 152 =
      [
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":1747,\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":1.747,\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":1.747,\"frequency_penalty\":1.747,\"presence_penalty\":-1.747,\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":1747,\"stop\":[\"b1747\"],\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"low1747\",\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":true}" ])
   ;
   check "D1747 20 body opts"
     (slice1747 152 160 =
      [
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"prompt_cache_key\":\"k1747\",\"verbosity\":\"low1747\",\"service_tier\":\"default1747\",\"metadata\":{\"k1747\":\"v1747\"},\"safety_identifier\":\"s1747\"}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"g1747\", which is not one of the request's tools" ])
   ;
   check "D1747 21 body tools"
     (slice1747 160 168 =
      [
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"\",\"description\":\"\",\"parameters\":null,\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"description\":\"d\",\"parameters\":{}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"system\",\"content\":\"s1747\"},{\"role\":\"user\",\"content\":\"u1747\"},{\"role\":\"assistant\",\"content\":\"a1747\"},{\"role\":\"user\",\"content\":\"v1747\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\\n<system-update>\\nx1747\\n</system-update>\"},{\"role\":\"user\",\"content\":\"v1747\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"system\",\"content\":\"s1747\"},{\"role\":\"user\",\"content\":\"<system-update>\\nx1747\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"system\",\"content\":\"\"},{\"role\":\"system\",\"content\":\"s1747\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1747 22 body msgs"
     (slice1747 168 176 =
      [
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"raw\",\"include_reasoning\":false,\"user\":\"u1747\"}";
        "{\"model\":\"gpt-oss-1747b\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"assistant\",\"content\":\"t1747\",\"reasoning\":\"r1747\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1747\"},{\"role\":\"user\",\"content\":\"u1747\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg=m1747 status=None code=None body=None http=None retry=None cause=None";
        "problem=internal msg= status=Some 1747 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=Rate limit exceeded1747 status=None code=None body=None http=None retry=None cause=None";
        "problem=quota msg=insufficient quota1747 status=Some 402 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1747 23 classify"
     (slice1747 176 184 =
      [
        "problem=internal msg=m status=Some 1747 code=Some invalid api key1747 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1747 code=Some model not found1747 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1747 code=None body=None http=None retry=Some 1747 cause=None";
        "problem=internal msg=m status=Some 1747 code=None body=None http=https://api.openai.com/v1747/1747/retry-after=1747 retry=None cause=None";
        "problem=internal msg=Context length exceeded1747 status=Some 1747 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1747 status=Some 1747 code=None body=None http=https://c1747/1747/ retry=None cause=None";
        "problem=internal msg=m1747b status=Some 1747 code=None body=None http=https://d1747/-1747/z1747=w retry=None cause=None";
        "true" ])
   ;
   check "D1747 24 http ci"
     (slice1747 184 192 =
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
   check "D1747 25 finish eos"
     (slice1747 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1764.47";
        "Some 0.";
        "None";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-" ])
   ;
   check "D1747 26 usage"
     (slice1747 200 208 =
      [
        "in=Some 1747. out=Some 1747. nonc=Some 1747. cr=None cw=None rs=None tot=Some 3494. cost=None src=-";
        "in=Some 1747. out=None nonc=Some 0. cr=Some 1747. cw=None rs=None tot=Some 1747. cost=None src=-";
        "in=None out=Some 1747. nonc=None cr=None cw=None rs=Some 1747. tot=Some 1747. cost=None src=-";
        "in=Some 1747.9 out=None nonc=Some 1747.9 cr=None cw=None rs=None tot=Some 1747.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.747 src=provider";
        "reasoning_content=r1747";
        "reasoning=r1747";
        "reasoning=r1747" ])
   ;
   check "D1747 27 reasoning"
     (slice1747 208 216 =
      [
        "None";
        "Some T1747";
        "None";
        "None";
        "None";
        "Ok[2] Tool_input_start e1747 g1747 | Tool_input_delta e1747 g1747 {} ;; Ok[3] Tool_input_end e1747 g1747 | Tool_call e1747 g1747 {} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 no1747 ;; Ok[2] Text_end text-0 | Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1747 28 step"
     (slice1747 216 224 =
      [
        "Error problem=unknown msg=boom1747 status=None code=Some c1747 body=Some {\"error\":{\"message\":\"boom1747\",\"code\":\"c1747\"}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1747 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1747 | Text_start text-0 | Text_delta text-0 a1747 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1747 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 3494. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 3494. cost=None src=-" ])
   ;
   check "D1747 29 step usage"
     (slice1747 224 232 =
      [
        "Ok[3] Raw {\"choices\":[{\"delta\":{\"content\":\"a1747\"},\"finish_reason\":\"stop\"}]} | Text_start text-0 | Text_delta text-0 a1747 ;; Ok[3] Raw \"[DONE]\" | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1747 ;; Ok[2] Reasoning_end reasoning-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1747 ;; Ok[2] Text_end text-0 | Finish unknown raw=eos1747 usage=None ;; finish: Ok[1] Finish unknown raw=eos1747 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1747 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 17.47 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 17.47 src=provider";
        "Ok[2] Tool_input_start d1747 g1747 | Tool_input_delta d1747 g1747 {\"y\":1747} ;; Ok[3] Tool_input_end d1747 g1747 | Tool_call d1747 g1747 {\"y\":1747} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1747 f1747 | Tool_input_delta c1747 f1747 {} | Tool_input_delta c1747 f1747 {} ;; Ok[3] Tool_input_end c1747 f1747 | Tool_input_error c1747 f1747 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1747 30 step tools"
     (slice1747 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1747 f1747 | Tool_input_delta c1747 f1747 not json1747 ;; Ok[3] Tool_input_end c1747 f1747 | Tool_input_error c1747 f1747 raw=not json1747 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1747 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1747 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1747 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1747 status=None code=None body=Some {\"error\":{\"message\":\"boom1747\"}} http=None retry=None cause=None" ])
   ;
   check "D1747 31 sse"
     (slice1747 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1747 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1747 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1747";
        "f1747,g1747";
        "";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1747\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"custom\",\"custom\":{\"name\":\"f1747\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1747\",\"input\":\"hi1747\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1747\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1747 32 tail"
     (slice1747 248 256 =
      [
        "{\"model\":\"org1747/m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[[1747],null,\"y1747\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1747 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late1747 status=None code=None body=Some {\"error\":{\"message\":\"late1747\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=Some 3494. out=None nonc=Some 3494. cr=None cw=None rs=None tot=Some 3494. cost=Some 1.747 src=provider";
        "unknown";
        "ogg; codecs=opus1747";
        "{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"cap1747\"}]}";
        "{\"model\":\"m1747\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1747\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":false}" ]))
  ;
  (* D1748 Provider_gemini four-hundred-twelfth
     deep boundary remainder: rotation D1745
     Provider_gemini four-hundred-eleventh/D1746
     Ai_core four-hundred-twelfth/D1747
     Provider_openai four-hundred-twelfth, this
     Provider_gemini four-hundred-twelfth, next
     D1749 Ai_core four-hundred-thirteenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1745-D1747 delivered awaiting
     muse booking, no pause.
     explore measured Provider_gemini
     1117 lines with four hundred and eleven prior
     faces still has a full remainder (181/256
     values differ from D1745 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     four-hundred-twelfth is taken. Pins flipped
     spellings/shapes (1748/3496 numerics, gen1748
     flips 215/215 gen574 pairs reverse b->a,
     same base as D1742 direction, opposite D1745,
     measured reverse missing 0
     forward missing 214,
     four-tier reverse+single best 1 pair0
     forward+single best 213 pair0,
     unique no-exception zero tier reverse,
     no-exception tier applied,
     no exception:
     gemini-2.055/gemini-2.505 present
     x1 each in body1745, reverse flip removes them
     and reintroduces gemini-2.050/gemini-2.500;
     32768/32767/131072/131073 present, reverse flip
     reintroduces 16384/16383/65536/65537;
     trailing gemini-2.5.17451 in body1745,
     ren+reverse-flip lands gemini-2.5.17480;
     pi/e/DBL_MAX/DBL_MIN absent and
     placeholder-protected, compound 1745.1745
     and 3490.1745 forms placeholder-guarded in ren,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/1/2/n/r/t,
     numeric-derived ren, see gen1748.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1745 spellings.
     (1748/3496 numerics pinned as-is).
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256 values).
     Residuals pinned as-is
     for muse ruling: report.md. *)
  (let module M1748 = struct
   module G1748 = Provider_gemini let js1748 = Provider_openai.json_to_string let obj1748 f1748 = Message.Object f1748
   let str1748 s1748 = Message.String s1748 let b1748 = string_of_bool
   let asset1748 source1748 media_type1748 : Ai_core.Media.asset = { source = source1748; media_type = media_type1748 }
   let url1748 url media_type1748 = asset1748 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1748 let ref1748 provider id media_type1748 =
   asset1748 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1748 let b64_1748 data media_type1748 =
   asset1748 (Ai_core.Media.Base64 { data; media_type = media_type1748 }) media_type1748
   let bytes1748 data media_type1748 = asset1748 (Ai_core.Media.Bytes { data; media_type = media_type1748 })
   media_type1748 let try1748 f1748 = try js1748 (f1748 ()) with Failure m1748 -> "Failure: " ^ m1748
   let req1748 ?(model1748 = "gemini-3-pro") msgs1748 =
   G1748.default_request ~provider:"google" ~model:model1748 msgs1748 let contents1748 ?model1748 msgs1748 =
   js1748 (Message.Array (G1748.lower_contents (req1748 ?model1748 msgs1748))) let call1748 id1748 name1748 ?signature1748
   ?(input1748 = obj1748 [ ("a", Message.Int 1) ]) () : G1748.tool_call =
   { id = id1748; name = name1748; input = input1748; signature = signature1748 }
   let asst1748 ?(text1748 = "") ?text_signature1748 ?reasoning1748 ?reasoning_signature1748 ?(tool_calls1748 = []) () =
   G1748.Assistant { text = text1748; text_signature = text_signature1748;
   reasoning = reasoning1748; reasoning_signature = reasoning_signature1748; tool_calls = tool_calls1748 }
   let mcp1748 asset1748 = Ai_core.Content_part.Media { asset = asset1748; filename = None; native = None }
   let tcp1748 t1748 = Ai_core.Content_part.Text t1748 let tool1748 name1748 : G1748.tool =
   Provider_openai.make_tool ~name:name1748 ~description:("d-" ^ name1748)
   ~input_schema:(obj1748 [ ("type", str1748 "object") ]) () let err1748 (e1748 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1748.problem e1748.message
   (match e1748.status with None -> "-" | Some i1748 -> string_of_int i1748) (Option.value e1748.code ~default:"-")
   (Option.value e1748.body ~default:"-") (Option.value e1748.cause ~default:"-") let native1748 = function
   | None -> "None" | Some l1748 -> String.concat "," (List.map (fun (k1748, v1748) -> k1748 ^ "=" ^ js1748 v1748) l1748)
   let usage1748 = function | None -> "None" | Some u1748 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1748.Turn.inputTokens with
   | None -> "-" | Some f1748 -> string_of_float f1748) (match u1748.outputTokens with
   | None -> "-" | Some f1748 -> string_of_float f1748) (match u1748.nonCachedInputTokens with
   | None -> "-" | Some f1748 -> string_of_float f1748) (match u1748.cacheReadInputTokens with
   | None -> "-" | Some f1748 -> string_of_float f1748) (match u1748.reasoningTokens with
   | None -> "-" | Some f1748 -> string_of_float f1748) (match u1748.totalTokens with
   | None -> "-" | Some f1748 -> string_of_float f1748) (match u1748.cost_usd with
   | None -> "-" | Some f1748 -> string_of_float f1748) (Option.value u1748.cost_source ~default:"-")
   let norm_id1748 id1748 = if String.length id1748 > 5 && String.sub id1748 0 5 = "tool_" then "tool_GEN" else id1748
   let ev1748 = function | Turn.Text_start t1748 -> "Text_start " ^ t1748.id | Turn.Text_delta t1748 ->
   "Text_delta " ^ t1748.id ^ " " ^ t1748.text ^ " native=" ^ native1748 t1748.native
   | Turn.Text_end t1748 -> "Text_end " ^ t1748.id ^ " native=" ^ native1748 t1748.native
   | Turn.Reasoning_start t1748 -> "Reasoning_start " ^ t1748.id | Turn.Reasoning_delta t1748 ->
   "Reasoning_delta " ^ t1748.id ^ " " ^ t1748.text ^ " native=" ^ native1748 t1748.native | Turn.Reasoning_end t1748 ->
   "Reasoning_end " ^ t1748.id ^ " native=" ^ native1748 t1748.native | Turn.Tool_call t1748 ->
   "Tool_call " ^ norm_id1748 t1748.id ^ " " ^ t1748.name ^ " " ^ js1748 t1748.input
   ^ " native=" ^ native1748 t1748.native | Turn.Finish t1748 ->
   "Finish " ^ Turn.finish_reason_to_string t1748.finish.reason
   ^ " raw=" ^ Option.value t1748.finish.raw ~default:"-" ^ " usage=" ^ usage1748 t1748.usage
   ^ " native=" ^ native1748 t1748.native | Turn.Raw r1748 -> "Raw " ^ js1748 r1748 | _ -> "Other" let evs1748 = function
   | Error e1748 -> "Error " ^ err1748 e1748 | Ok es1748 -> Printf.sprintf "Ok[%d] %s" (List.length es1748)
   (String.concat " | " (List.map ev1748 es1748))
   let step1_1748 payload1748 = evs1748 (G1748.step (G1748.create_parser ()) payload1748) let seq1748 payloads1748 =
   let parser1748 = G1748.create_parser () in
   let steps1748 = List.map (fun p1748 -> evs1748 (G1748.step parser1748 p1748)) payloads1748 in
   String.concat " ;; " steps1748 ^ " ;; finish: " ^ evs1748 (Ok (G1748.finish_events parser1748))
   let seqnr1748 items1748 = let parser1748 = G1748.create_parser () in let steps1748 = List.map (fun item1748 ->
   match item1748 with | `S s1748 -> evs1748 (G1748.step parser1748 s1748)
   | `N -> "next:" ^ evs1748 (Ok (G1748.next_request parser1748))) items1748 in String.concat " ;; " steps1748
   ^ " ;; finish: " ^ evs1748 (Ok (G1748.finish_events parser1748)) let cand1748 parts1748 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1748 let gen1748 r1748 =
   js1748 (Option.value (G1748.generation_config r1748) ~default:Message.Null)
   let body1748 r1748 = js1748 (G1748.body r1748) let contains1748 needle1748 hay1748 =
   let n1748 = String.length needle1748 and h1748 = String.length hay1748 in let rec go1748 i1748 = i1748 + n1748 <= h1748
   && (String.sub hay1748 i1748 n1748 = needle1748 || go1748 (i1748 + 1)) in go1748 0 let collected1748 = ref []
   let p1748 _label1748 value1748 = let buf1748 = Buffer.create (String.length value1748) in String.iter (function
   | '\n' -> Buffer.add_string buf1748 "\\n" | '\t' -> Buffer.add_string buf1748 "\\t"
   | '\r' -> Buffer.add_string buf1748 "\\r" | c1748 -> Buffer.add_char buf1748 c1748) value1748;
   collected1748 := Buffer.contents buf1748 :: !collected1748
   let () =
   (* A path consts (8) *)
   p1748 "path slash" (G1748.path "m1748:x"); p1748 "path paren" (G1748.path "m1748{y}");
   p1748 "path star" (G1748.path "m1748@x"); p1748 "path dquote" (G1748.path "m1748~q");
   p1748 "path models nested" (G1748.path "models/m1748/");
   p1748 "consts base sentinel min" (G1748.default_base_url ^ "@" ^ string_of_int (G1748.min_thinking_budget - 1748)
   ^ "@" ^ G1748.skip_thought_signature_validator);
   p1748 "native keys order" (String.concat "|" G1748.native_keys);
   p1748 "lower starts edges" (G1748.lower "1748GeMiNi" ^ " " ^ b1748 (G1748.starts_with "gemini" "gemini-1748")
   ^ " " ^ b1748 (G1748.starts_with "g" "") ^ " " ^ b1748 (G1748.starts_with "g" "g1748"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1748 ("routes " ^ m) (b1748 (G1748.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash-1748x"; "gemini-2.5-pro1748x"; "gemini-2.5_flash-1748"; "gemini-2.5@1748";
   "gemini-2.5#1748"; "gemini-2.5$1748"; "gemini-2.5*1748"; "gemini-2.5!1748";
   "gemini-2.5.17480"; "gemini-2.51"; "gemini-2.500"; "gemini-2.050";
   "gemini-live-2.5-flash1748"; "gemini-1748-2.5-live"; "GEMINI-2.5-PRO"; "gemini-2.5\r1748" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1748 ("omits " ^ m) (b1748 (G1748.omits_function_call_ids m)))
   [ "gemini-6"; "gemini-14"; "gemini-15"; "gemini-21";
   "gemini-1748-flash"; "gemini-00003"; "gemini-live-6"; "gemini-live-14";
   "gemini-live-1748-flash"; "gemma-5"; "gemini-3496-pro"; " gemini-1748";
   "gemini-3.000"; "gemini-31-pro"; "gemini-3-flash1748"; "gemini-live-3-flash-1748" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1748 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1748.fit_thinking_budget b m)))
   [ (3496, Some 563); (1748, Some 1145); (1748, Some 573); (1748, Some 563);
   (16384, None); (16383, None); (-1748, Some 3496); (4, Some 1748);
   (1748, Some (-1748)); (65536, Some 65536); (65537, None); (9, Some 13) ];
   (* E escape wrap text tool config (16) *)
   p1748 "escape quotes" (G1748.escape_system_update_text "'1748'&");
   p1748 "escape double amp" (G1748.escape_system_update_text "&lt;1748&gt;");
   p1748 "wrap space only" (String.escaped (G1748.wrap_system_update "\t"));
   p1748 "wrap crlf" (String.escaped (G1748.wrap_system_update "a1748\tb1748\t"));
   p1748 "text part sig empty" (js1748 (G1748.text_part ~signature:"\n" "v1748"));
   p1748 "text part empty sig" (js1748 (G1748.text_part ~signature:"" "x1748"));
   p1748 "lower tool schema string" (js1748 (G1748.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(obj1748 [ ("n1748", Message.Int 1748) ]) ())));
   p1748 "lower tool schema null" (js1748 (G1748.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:Message.Null ())));
   p1748 "lower tool schema float" (js1748 (G1748.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Float (-17.48)) ())));
   p1748 "tool config required" (js1748 (G1748.lower_tool_config (G1748.Function "")));
   p1748 "tool config none" (js1748 (G1748.lower_tool_config G1748.None_choice));
   p1748 "tool config function spaces" (js1748 (G1748.lower_tool_config G1748.Required));
   p1748 "escape unicode lt" (G1748.escape_system_update_text "1748>\240\159\152\128");
   p1748 "wrap nested tags" (G1748.wrap_system_update "</system-update>1748<system-update>");
   p1748 "lower tool desc empty" (js1748 (G1748.lower_tool
   (Provider_openai.make_tool ~name:"" ~description:"d1748" ~input_schema:(obj1748 [ ("type", str1748 "1748") ]) ())));
   p1748 "lower content part text" (js1748 (G1748.lower_content_part (tcp1748 "x1748")));
   (* F media part (16) *)
   p1748 "media video Gs mixed" (try1748 (fun () -> G1748.media_part (url1748 "gs://b1748/v1748.mov" "video/quicktime")));
   p1748 "media image https url" (try1748 (fun () -> G1748.media_part (url1748 "https://h1748/i1748.png#1748" "image/png")));
   p1748 "media pdf http url" (try1748 (fun () -> G1748.media_part (url1748 "http://h1748/a1748.flac" "audio/flac")));
   p1748 "media data uri video" (try1748 (fun () -> G1748.media_part (url1748 "data:video/mp4;base64,AA1748" "video/mp4")));
   p1748 "media ref google video" (try1748 (fun () -> G1748.media_part (ref1748 "google" "files/1748" "video/mp4")));
   p1748 "media bytes wav" (try1748 (fun () -> G1748.media_part (bytes1748 "GIF1748" "image/gif")));
   p1748 "media b64 pdf" (try1748 (fun () -> G1748.media_part (b64_1748 "BB1748" "application/pdf")));
   p1748 "media url audio mp3" (try1748 (fun () -> G1748.media_part (url1748 "gs://b1748/a1748.ogg" "audio/ogg")));
   p1748 "media type svg" (try1748 (fun () -> G1748.media_part (b64_1748 "AA1748" "image/svg+xml")));
   p1748 "media type empty" (try1748 (fun () -> G1748.media_part (b64_1748 "" "image/png")));
   p1748 "media type slash only" (try1748 (fun () -> G1748.media_part (b64_1748 "AA1748" "image/")));
   p1748 "media bytes empty video" (try1748 (fun () -> G1748.media_part (bytes1748 "x1748" "audio/wav")));
   p1748 "media ref other provider" (try1748 (fun () -> G1748.media_part (ref1748 "openai" "file-1748" "image/png")));
   p1748 "media gs pdf url" (try1748 (fun () -> G1748.media_part (url1748 "gs://b1748/d1748.txt" "text/plain")));
   p1748 "media b64 webp" (try1748 (fun () -> G1748.media_part (b64_1748 "AA1748" "image/webp")));
   p1748 "media video gs query" (try1748 (fun () -> G1748.media_part (url1748 "gs://b1748/v1748.webm" "video/webm")));
   (* G contents basic system (20) *)
   p1748 "contents system only" (contents1748 [ G1748.System "s1748"; G1748.User "u1748"; G1748.System "t1748" ]);
   p1748 "contents user assistant" (contents1748 [ G1748.User "u1748"; asst1748 ~text1748:"a1748" () ]);
   p1748 "contents reasoning sig" (contents1748 [ asst1748 ~reasoning1748:"r1748" ~reasoning_signature1748:"rs1748" () ]);
   p1748 "contents text sig reasoning sig" (contents1748 [ asst1748 ~text1748:"t1748" ~text_signature1748:"ts1748" () ]);
   p1748 "contents user content media only" (contents1748
   [ G1748.User_content [ tcp1748 "x1748"; mcp1748 (b64_1748 "AA1748" "image/png") ] ]);
   p1748 "contents assistant content text only" ((try contents1748 [ G1748.Assistant_content [ tcp1748 "a1748"; mcp1748 (b64_1748 "AA1748" "image/png") ] ] with Failure m1748 -> "Failure: " ^ m1748));
   p1748 "contents result then assistant" (contents1748
   [ G1748.User "u1748"; G1748.Tool_result { id = "c1748"; name = "f"; content = "r1748" } ]);
   p1748 "contents system user system user" (contents1748
   [ asst1748 ~text1748:"a1748" (); G1748.System "s1748"; G1748.User "u1748" ]);
   p1748 "contents reasoning sig only empty" (contents1748 [ asst1748 ~text1748:"" ~reasoning1748:"" () ]);
   p1748 "contents empty assistant" (contents1748 [ asst1748 () ]);
   p1748 "contents user spaces" (contents1748 [ G1748.User "   " ]);
   p1748 "contents system tab merge" (contents1748 [ G1748.System "\t1748\r" ]);
   p1748 "contents two results diff" (contents1748
   [ G1748.Tool_result { id = "c1"; name = "f"; content = "r1748" };
   G1748.Tool_result { id = "c2"; name = "g1748"; content = "s1748" } ]);
   p1748 "contents user content empty" (contents1748 [ G1748.User_content [ tcp1748 "" ] ]);
   p1748 "contents assistant content empty" (contents1748 [ G1748.Assistant_content [ tcp1748 "" ] ]);
   p1748 "contents live3 call keep" (contents1748 ~model1748:"gemini-3-flash"
   [ asst1748 ~tool_calls1748:[ call1748 "id1748" "f" () ] () ]);
   p1748 "contents gemini2 call omit" (contents1748 ~model1748:"gemini-2.5-flash"
   [ asst1748 ~tool_calls1748:[ call1748 "id1748" "f" () ] () ]);
   p1748 "contents user emoji" (contents1748 [ G1748.User "\240\159\152\1281748 <x>" ]);
   p1748 "contents system tags" (contents1748 [ G1748.System " 1748 " ]);
   p1748 "contents assistant text spaces" (contents1748 [ asst1748 ~text1748:"\t1748\n" () ]);
   (* H calls results tool content (24) *)
   p1748 "calls four unsigned" (contents1748 [ asst1748 ~tool_calls1748:
   [ call1748 "c1" "a" (); call1748 "c2" "b" (); call1748 "c3" "c" (); call1748 "c4" "d" () ] () ]);
   p1748 "calls signed first only" (contents1748 [ asst1748 ~tool_calls1748:
   [ call1748 "c1" "a" ~signature1748:"s1748" (); call1748 "c2" "b" (); call1748 "c3" "c" () ] () ]);
   p1748 "calls signed last only" (contents1748 [ asst1748 ~tool_calls1748:
   [ call1748 "c1" "a" ~signature1748:"" (); call1748 "c2" "b" ~signature1748:"s1748" () ] () ]);
   p1748 "call input string" (contents1748 [ asst1748 ~tool_calls1748:[ call1748 "c1748" "f" ~input1748:(str1748 "") () ] () ]);
   p1748 "call input int" (contents1748 [ asst1748 ~tool_calls1748:[ call1748 "c1748" "f" ~input1748:(Message.Float 17.48) () ] () ]);
   p1748 "call input bool" (contents1748 [ asst1748 ~tool_calls1748:[ call1748 "c1748" "f" ~input1748:(Message.Bool false) () ] () ]);
   p1748 "call input nested array" (contents1748 [ asst1748 ~tool_calls1748:[ call1748 "c1748" "f"
   ~input1748:(obj1748 [ ("x1748", Message.Array [ Message.Int 3496 ]) ]) () ] () ]);
   p1748 "result spaces content" (contents1748 [ G1748.Tool_result { id = "c1748"; name = "f"; content = "" } ]);
   p1748 "result json like" (contents1748 [ G1748.Tool_result { id = "c1748"; name = "f"; content = "[1748]" } ]);
   p1748 "results same id diff name" (contents1748
   [ G1748.Tool_result { id = "c1748"; name = "f"; content = "r1748" };
   G1748.Tool_result { id = "c1748"; name = "f"; content = "s1748" } ]);
   p1748 "tool content media only modern" (contents1748 [ G1748.Tool_result_content { id = "c1748"; name = "f";
   content = [ tcp1748 ""; mcp1748 (b64_1748 "AA1748" "image/png") ] } ]);
   p1748 "tool content legacy text only" (contents1748 ~model1748:"gemini-2.5-pro"
   [ G1748.Tool_result_content { id = "c1748"; name = "f"; content = [ mcp1748 (b64_1748 "AA1748" "image/png"); tcp1748 "a1748" ] } ]);
   p1748 "pending flush by user" ((try contents1748 [ G1748.Tool_result_content { id = "c1748"; name = "f";
   content = [ mcp1748 (url1748 "gs://b1748/v1748.mov" "video/quicktime") ] }; G1748.User "next1748" ] with Failure m1748 -> "Failure: " ^ m1748));
   p1748 "pending flush by result" (contents1748 [ G1748.Tool_result_content { id = "c1748"; name = "f";
   content = [ mcp1748 (b64_1748 "AA1748" "image/png") ] };
   G1748.Tool_result { id = "c2"; name = "g"; content = "r1748" } ]);
   p1748 "result omit gemini2" (contents1748 ~model1748:"gemini-2-flash"
   [ G1748.Tool_result { id = "c1748"; name = "f"; content = "r1748" } ]);
   p1748 "result keep gemini3" (contents1748 ~model1748:"gemini-3-pro"
   [ G1748.Tool_result { id = "c1748"; name = "f"; content = "r1748" } ]);
   p1748 "call name unicode" (contents1748 [ asst1748 ~tool_calls1748:[ call1748 "c1748" "f1748.g" () ] () ]);
   p1748 "call id spaces" (contents1748 [ asst1748 ~tool_calls1748:[ call1748 "" "f1748" () ] () ]);
   p1748 "result name empty" (contents1748 [ G1748.Tool_result { id = ""; name = "f1748"; content = "r1748" } ]);
   p1748 "tool content three texts" (contents1748 [ G1748.Tool_result_content { id = "c1748"; name = "f";
   content = [ tcp1748 "a1748"; tcp1748 "b1748"; tcp1748 "c1748" ] } ]);
   p1748 "tool content media text media" (contents1748 [ G1748.Tool_result_content { id = "c1748"; name = "f";
   content = [ mcp1748 (b64_1748 "AA1748" "image/png"); tcp1748 "post1748"; mcp1748 (b64_1748 "BB1748" "image/jpeg") ] } ]);
   p1748 "tool content legacy bytes text" ((try contents1748 ~model1748:"gemini-2.5-flash"
   [ G1748.Tool_result_content { id = "c1748"; name = "f"; content =
   [ mcp1748 (bytes1748 "x1748" "audio/wav"); tcp1748 "tail1748" ] } ] with Failure m1748 -> "Failure: " ^ m1748));
   p1748 "tool content modern ref inline" ((try contents1748 [ G1748.Tool_result_content { id = "c1748"; name = "f";
   content = [ tcp1748 "cap1748"; mcp1748 (ref1748 "google" "files/1748" "image/png") ] } ] with Failure m1748 -> "Failure: " ^ m1748));
   p1748 "calls text reasoning calls" (contents1748 [ asst1748 ~text1748:"t1748" ~reasoning1748:"r1748"
   ~tool_calls1748:[ call1748 "c1" "a" ~signature1748:"s1748" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1748 [ G1748.User "hi1748" ] in
   p1748 "gen temp zero" (gen1748 { req0 with temperature = Some 3.748 });
   p1748 "gen temp negative" (gen1748 { req0 with temperature = Some 0. });
   p1748 "gen top p one" (gen1748 { req0 with top_p = Some 1.748 });
   p1748 "gen top k zero" (gen1748 { req0 with top_k = Some 1748 });
   p1748 "gen seed negative" (gen1748 { req0 with seed = Some 3496 });
   p1748 "gen max zero" (gen1748 { req0 with max_tokens = Some (-1748) });
   p1748 "gen penalties zero" (gen1748 { req0 with frequency_penalty = Some 0.; presence_penalty = Some (-0.) });
   p1748 "gen stop empty list" (gen1748 { req0 with stop = Some [] });
   p1748 "gen stop one empty" (gen1748 { req0 with stop = Some [ "1748" ] });
   p1748 "gen budget zero" (gen1748 { req0 with options = { G1748.default_options with thinking_config =
   Some { G1748.thinking_budget = Some 1748; include_thoughts = Some true; thinking_level = None } } });
   p1748 "gen budget negative" (gen1748 { req0 with options = { G1748.default_options with thinking_config =
   Some { G1748.thinking_budget = Some 3496; include_thoughts = None; thinking_level = Some "high" } } });
   p1748 "gen include false" (gen1748 { req0 with options = { G1748.default_options with thinking_config =
   Some { G1748.thinking_budget = Some 65536; include_thoughts = Some true; thinking_level = Some "medium1748" } } });
   p1748 "gen level high" (gen1748 { req0 with options = { G1748.default_options with thinking_config =
   Some { G1748.thinking_budget = None; include_thoughts = None; thinking_level = Some "HIGH1748" } } });
   p1748 "gen level High caps" (gen1748 { req0 with options = { G1748.default_options with thinking_config =
   Some { G1748.thinking_budget = None; include_thoughts = None; thinking_level = Some " minimal " } } });
   p1748 "gen level empty" (gen1748 { req0 with options = { G1748.default_options with thinking_config =
   Some { G1748.thinking_budget = None; include_thoughts = None; thinking_level = Some "1748" } } });
   p1748 "body cached spaces" (body1748 { req0 with options = { G1748.default_options with cached_content = Some "" } });
   p1748 "body tier flex" (body1748 { req0 with options = { G1748.default_options with service_tier = Some "standard1748" } });
   p1748 "body tier unknown" (body1748 { req0 with options = { G1748.default_options with service_tier = Some "" } });
   p1748 "body labels empty key val" (body1748 { req0 with options = { G1748.default_options with
   labels = [ ("k1748", "v1748"); ("k1748", "w1748") ] } });
   p1748 "body safety array" (body1748 { req0 with options = { G1748.default_options with
   safety_settings = Some (Message.Array [ Message.Int 1748 ]) } });
   p1748 "body safety null" (body1748 { req0 with options = { G1748.default_options with
   safety_settings = Some (str1748 "1748") } });
   p1748 "body safety int" (body1748 { req0 with options = { G1748.default_options with
   safety_settings = Some (Message.Bool false) } });
   p1748 "body system one empty" (body1748 { req0 with system = [ "s1748" ] });
   p1748 "body tools two" (body1748 { req0 with tools = [ tool1748 "f1748" ] });
   p1748 "body choice required no tools" (body1748 { req0 with tool_choice = Some G1748.Required });
   p1748 "body choice auto tools" (body1748 { req0 with tools = [ tool1748 "f1748"; tool1748 "g1748" ]; tool_choice = Some G1748.None_choice });
   p1748 "body model legacy" (body1748 (req1748 ~model1748:"gemini-1748" [ G1748.User "hi1748" ]));
   p1748 "gen all fields" (gen1748 { req0 with max_tokens = Some 1748; temperature = Some 17.48;
   top_p = Some (-1.748); top_k = Some 3496; seed = Some (-3496); stop = Some [ ""; "x1748" ] });
   (* J error of event (16) *)
   let eoe s = err1748 (G1748.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1748 "err code 400 plain" (eoe {|{"error":{"message":"ia1748","code":400,"status":"FAILED_PRECONDITION"}}|});
   p1748 "err code 401" (eoe {|{"error":{"message":"ua1748","code":401,"status":"PERMISSION_DENIED"}}|});
   p1748 "err code 403 plain" (eoe {|{"error":{"message":"pd1748","code":403,"status":"PERMISSION_DENIED1748"}}|});
   p1748 "err code 429 plain" (eoe {|{"error":{"message":"rl1748","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1748 "err code 500 plain" (eoe {|{"error":{"message":"int1748","code":501}}|});
   p1748 "err code 502" (eoe {|{"error":{"message":"bg1748","code":503}}|});
   p1748 "err code 503 no status" (eoe {|{"error":{"message":"de1748","code":504,"status":"UNAVAILABLE"}}|});
   p1748 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1748","code":404}}|});
   p1748 "err message empty" (eoe {|{"error":{"code":400}}|});
   p1748 "err code string numeric" (eoe {|{"error":{"message":"m1748","code":"400"}}|});
   p1748 "err code float" (eoe {|{"error":{"message":"m1748","code":429.9}}|});
   p1748 "err null fields" (eoe {|{"error":true}|});
   p1748 "err empty object" (eoe {|{"error":null}|});
   p1748 "err details message" (eoe {|{"error":{"message":"m1748","code":400,"details":{"x":1748}}}|});
   p1748 "err status lowercase" (eoe {|{"error":{"message":"m1748","code":400,"status":""}}|});
   p1748 "err top level string" (eoe {|1748|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1748.map_finish_reason r tc) in
   p1748 "fin stop no tools" (fin (Some "STOP") true);
   p1748 "fin max tokens tools" (fin (Some "MAX_TOKENS") false);
   p1748 "fin safety no tools" (fin (Some "SAFETY") false);
   p1748 "fin recitation" (fin (Some "RECITATION1748") false);
   p1748 "fin blocklist" (fin (Some "blocklist") true);
   p1748 "fin prohibited content" (fin (Some "PROHIBITED") false);
   p1748 "fin spii" (fin (Some "SPII1748") true);
   p1748 "fin image prohibited" (fin (Some "IMAGE_SAFETY") false);
   p1748 "fin image other" (fin (Some "IMAGE_OTHER1748") false);
   p1748 "fin other" (fin (Some "") false);
   p1748 "fin unspecified no tools" (fin None true);
   p1748 "terminal stop" (match G1748.terminal_finish_reason (Some "STOP") with None -> "none" | Some s -> s);
   p1748 "terminal max tokens" (match G1748.terminal_finish_reason (Some "SAFETY") with None -> "none" | Some s -> s);
   p1748 "terminal other" (match G1748.terminal_finish_reason (Some "OTHER") with None -> "none" | Some s -> s);
   p1748 "terminal none" (match G1748.terminal_finish_reason (Some "1748") with None -> "none" | Some s -> s);
   p1748 "filtered recitation" (b1748 (G1748.content_filtered (Some "RECITATION")));
   p1748 "filtered blocklist" (b1748 (G1748.content_filtered (Some "PROHIBITED_CONTENT")));
   p1748 "filtered spii" (b1748 (G1748.content_filtered (Some "STOP")));
   p1748 "filtered none" (b1748 (G1748.content_filtered None));
   p1748 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1748.error_finish_reasons)
   (List.length G1748.recoverable_finish_reasons) (List.length G1748.content_filter_reasons));
   (* L usage continued (20) *)
   let mu s = usage1748 (G1748.map_usage (Stream.Json.parse_opt s)) in
   p1748 "usage prompt only" (mu {|{"promptTokenCount":1748}|});
   p1748 "usage candidates only" (mu {|{"candidatesTokenCount":1748}|});
   p1748 "usage total only" (mu {|{"totalTokenCount":1748}|});
   p1748 "usage thoughts only" (mu {|{"thoughtsTokenCount":1748}|});
   p1748 "usage cached only" (mu {|{"cachedContentTokenCount":1748}|});
   p1748 "usage tooluse only" (mu {|{"toolUsePromptTokenCount":3496}|});
   p1748 "usage negative prompt" (mu {|{"promptTokenCount":-3496,"candidatesTokenCount":-1748}|});
   p1748 "usage float counts" (mu {|{"promptTokenCount":1748.5,"candidatesTokenCount":3496.5}|});
   p1748 "usage cost string" (mu {|{"cost":"1748","promptTokenCount":1748}|});
   p1748 "usage empty object" (mu {|{}|});
   p1748 "usage null json" (mu {|{"trafficType":"1748","promptTokenCount":3496}|});
   p1748 "usage extra fields" (mu {|{"promptTokenCount":1748,"candidatesTokenCount":1748,"totalTokenCount":1748,"cachedContentTokenCount":3496,"thoughtsTokenCount":3496,"toolUsePromptTokenCount":1748,"cost":17.48}|});
   let cont ss = usage1748 (G1748.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1748 "continued empty" (cont []);
   p1748 "continued single" (cont [ {|{"candidatesTokenCount":1748,"cost":2.748}|} ]);
   p1748 "continued three cost" (cont
   [ {|{"promptTokenCount":1748,"candidatesTokenCount":5}|}; {|{"promptTokenCount":3496,"candidatesTokenCount":6}|};
   {|{"promptTokenCount":1748,"candidatesTokenCount":7}|} ]);
   p1748 "continued prompt last diff" (cont
   [ {|{"promptTokenCount":3496,"cachedContentTokenCount":1748,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":1748,"candidatesTokenCount":2}|} ]);
   p1748 "continued cached sum" (cont
   [ {|{"thoughtsTokenCount":3496,"totalTokenCount":1748}|}; {|{"thoughtsTokenCount":1748,"totalTokenCount":3496}|} ]);
   p1748 "continued thoughts none" (cont
   [ {|{"promptTokenCount":1748,"cost":3.748}|}; {|{"promptTokenCount":3496,"cost":1.748}|} ]);
   p1748 "sum tokens empty" (match G1748.sum_tokens [] with None -> "none" | Some f -> string_of_float f);
   p1748 "sum tokens single neg" (match G1748.sum_tokens [ Some (-1748.) ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1748 "step text finish same" (seq1748
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"hi1748"}]}}]}|} ]);
   p1748 "step call finish same" (seq1748
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"functionCall":{"id":"c1748","name":"f","args":{"x":1748}}},{"text":"post1748"}]}}]}|} ]);
   p1748 "step reasoning only frame" (step1_1748 (cand1748 {|{"text":"t1748","thoughtSignature":"ts1748"}|}));
   p1748 "step two calls same frame" (step1_1748 (cand1748
   {|{"functionCall":{"id":"c1","name":"f","args":{"y":1748}}},{"functionCall":{"id":"c2","name":"g","args":{}}}|}));
   p1748 "step thought sig only part" (step1_1748 (cand1748 {|{"text":"t1748","thought":false,"thoughtSignature":"sig1748"}|}));
   p1748 "step text empty no thought" (seq1748 [ cand1748 {|{"text":"","thought":true}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1748 "step call args string" (step1_1748 (cand1748 {|{"functionCall":{"id":"c1748","name":"f","args":1748}}|}));
   p1748 "step call args int" (step1_1748 (cand1748 {|{"functionCall":{"id":"c1748","name":"f","args":true}}|}));
   p1748 "step call args null" (step1_1748 (cand1748 {|{"functionCall":{"id":"c1748","name":"f","args":"x1748"}}|}));
   p1748 "step call args array" (step1_1748 (cand1748 {|{"functionCall":{"id":null,"name":"f","args":{}}}|}));
   p1748 "step call id numeric" (step1_1748 (cand1748 {|{"functionCall":{"id":"c1748","args":{}}}|}));
   p1748 "step call name numeric" (step1_1748 (cand1748 {|{"functionCall":{"name":"f","args":{}}}|}));
   p1748 "step executable code part" (step1_1748 (cand1748 {|{"codeExecutionResult":{"outcome":"OUTCOME_OK1748","output":"1748"}}|}));
   p1748 "step inline missing mime" (step1_1748 (cand1748 {|{"inlineData":{"mimeType":"image/png"}}|}));
   p1748 "step inline missing data" (step1_1748 (cand1748 {|{"inlineData":{"mimeType":1748,"data":"AA1748"}}|}));
   p1748 "step file data part" (step1_1748 (cand1748 {|{"fileData":{"mimeType":"video/mp4","fileUri":"gs://b1748/v1748.mov"}}|}));
   p1748 "step candidate index" (step1_1748
   {|{"candidates":[{"index":0,"finishReason":"STOP"}]}|});
   p1748 "step finish numeric" (seq1748 [ {|{"candidates":[{"finishReason":null}]}|} ]);
   p1748 "step usage only frame" (seq1748 [ {|{"usageMetadata":{"promptTokenCount":1748}}|} ]);
   p1748 "step feedback other" (seq1748 [ {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1748 "step error code string" (step1_1748 {|{"error":{"message":"m1748","code":429,"status":"RESOURCE_EXHAUSTED"}}|});
   p1748 "step candidates empty" (seq1748 [ {|{"candidates":[]}|} ]);
   p1748 "step candidates null" (seq1748 [ {|{"candidates":null}|} ]);
   p1748 "step top array" (step1_1748 {|{}|});
   p1748 "step top number" (step1_1748 {|"x1748"|});
   p1748 "step role MODEL caps" (step1_1748 {|{"candidates":[{"content":{"role":"MODEL1748","parts":[{"text":"hi1748"}]}}]}|});
   p1748 "step text thought false" (step1_1748 (cand1748 {|{"text":"hi1748","thought":false}|}));
   p1748 "step text thought string" (step1_1748 (cand1748 {|{"functionCall":{"id":"c1748","name":"f","args":{}},"thoughtSignature":"cs1748"},{"text":"hi1748"}|}));
   (* N seq finish next sse (16) *)
   p1748 "seq text then error" (seq1748 [ cand1748 {|{"text":"hi1748"}|};
   {|{"candidates":[{"finishReason":"SAFETY"}]}|} ]);
   p1748 "seq call finish max" (seq1748 [ cand1748 {|{"functionCall":{"id":"c1748","name":"f","args":{}}}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1748 "seq next before any" (seqnr1748 [ `S {|{"text":"hi1748"}|}; `N ]);
   p1748 "seq next after finish" (seqnr1748 [ `N; `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N ]);
   p1748 "sse crlf" (evs1748 (G1748.parse_sse ("data: " ^ cand1748 {|{"text":"hi1748"}|} ^ "\n")));
   p1748 "sse multiline data" (evs1748 (G1748.parse_sse ("id: 1748\ndata: " ^ cand1748 {|{"text":"hi1748"}|} ^ "\n\n")));
   p1748 "sse done marker" (evs1748 (G1748.parse_sse "data: [DONE]\n\n"));
   p1748 "sse empty body" (evs1748 (G1748.parse_sse ""));
   p1748 "sse include raw error" (evs1748 (G1748.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1748\",\"code\":500}}\n\n"));
   p1748 "seq two finishes" (seq1748 [ {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1748 "seq feedback then finish" (seq1748 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"promptFeedback":{"blockReason":"SAFETY"}}|} ]);
   p1748 "seq usage twice finish" (seq1748
   [ {|{"usageMetadata":{"promptTokenCount":3496,"candidatesTokenCount":2}}|};
   {|{"usageMetadata":{"promptTokenCount":1748,"candidatesTokenCount":1},"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1748 "sse custom route valid" (evs1748 (G1748.parse_sse ~route:"google/generate1748"
   ("data: " ^ cand1748 {|{"text":"hi1748"}|} ^ "\n\n")));
   p1748 "sse custom metadata key" (evs1748 (G1748.parse_sse ~metadata_key:"google1748"
   ("data: " ^ cand1748 {|{"text":"hi1748"}|} ^ "\n\n")));
   p1748 "seq reasoning call sig" (seq1748 [ cand1748 {|{"functionCall":{"id":"c1748","name":"f","args":{}},"thoughtSignature":"cs1748"}|};
   cand1748 {|{"text":"r1748","thought":true,"thoughtSignature":"rs1748"}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1748 "finish events empty parser" (evs1748 (Ok (G1748.next_request (G1748.create_parser ()))))
   end in
   let all1748 = List.rev !M1748.collected1748 in
   let slice1748 a1748 b1748 =
     List.filteri (fun i1748 _ -> i1748 >= a1748 && i1748 < b1748) all1748
   in
   check "D1748 1 path consts"
     (slice1748 0 8 =
      [
        "/models/m1748:x:streamGenerateContent?alt=sse";
        "/models/m1748{y}:streamGenerateContent?alt=sse";
        "/models/m1748@x:streamGenerateContent?alt=sse";
        "/models/m1748~q:streamGenerateContent?alt=sse";
        "/models/models/m1748/:streamGenerateContent?alt=sse";
        "https://generativelanguage.googleapis.com/v1beta@-1236@skip_thought_signature_validator";
        "cachedContent|safetySettings|serviceTier|thinkingConfig";
        "1748gemini true false true" ])
   ;
   check "D1748 2 legacy suffix punct"
     (slice1748 8 16 =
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
   check "D1748 3 legacy version caps"
     (slice1748 16 24 =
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
   check "D1748 4 omits majors"
     (slice1748 24 32 =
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
   check "D1748 5 omits live gemma"
     (slice1748 32 40 =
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
   check "D1748 6 fit escape wrap"
     (slice1748 40 48 =
      [
        "512";
        "572";
        "512";
        "512";
        "16384";
        "16383";
        "-1748";
        "4" ])
   ;
   check "D1748 7 escape tool schema"
     (slice1748 48 56 =
      [
        "512";
        "32768";
        "65537";
        "512";
        "'1748'&amp;";
        "&amp;lt;1748&amp;gt;";
        "<system-update>\\n\\t\\n</system-update>";
        "<system-update>\\na1748\\tb1748\\t\\n</system-update>" ])
   ;
   check "D1748 8 tool config media"
     (slice1748 56 64 =
      [
        "{\"text\":\"v1748\",\"thoughtSignature\":\"\\n\"}";
        "{\"text\":\"x1748\",\"thoughtSignature\":\"\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":{\"n1748\":1748}}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":null}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":-17.48}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"\"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"NONE\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\"}}" ])
   ;
   check "D1748 9 media ref bytes"
     (slice1748 64 72 =
      [
        "1748&gt;\240\159\152\128";
        "<system-update>\\n&lt;/system-update&gt;1748&lt;system-update&gt;\\n</system-update>";
        "{\"name\":\"\",\"description\":\"d1748\",\"parametersJsonSchema\":{\"type\":\"1748\"}}";
        "{\"text\":\"x1748\"}";
        "{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1748/v1748.mov\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1748 10 media types gs"
     (slice1748 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"files/1748\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/gif\",\"data\":\"R0lGMTc0OA==\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/pdf\",\"data\":\"BB1748\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/svg+xml\",\"data\":\"AA1748\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/\",\"data\":\"AA1748\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDE3NDg=\"}}" ])
   ;
   check "D1748 11 contents system sig"
     (slice1748 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/webp\",\"data\":\"AA1748\"}}";
        "{\"fileData\":{\"mimeType\":\"video/webm\",\"fileUri\":\"gs://b1748/v1748.webm\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1748\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1748\"},{\"text\":\"<system-update>\\nt1748\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1748\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1748\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1748\",\"thought\":true,\"thoughtSignature\":\"rs1748\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1748\",\"thoughtSignature\":\"ts1748\"}]}]" ])
   ;
   check "D1748 12 contents empty lists"
     (slice1748 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"x1748\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1748\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1748\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1748\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1748\"}]},{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1748\"}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"a1748\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1748\\n</system-update>\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1748\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"   \"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\t1748\\r\\n</system-update>\"}]}]" ])
   ;
   check "D1748 13 contents omit emoji"
     (slice1748 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1748\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g1748\",\"response\":{\"name\":\"g1748\",\"content\":\"s1748\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1748\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\240\159\152\1281748 <x>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n 1748 \\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\t1748\\n\"}]}]" ])
   ;
   check "D1748 14 calls signed inputs"
     (slice1748 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c4\",\"name\":\"d\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1748\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}}},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1748\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1748\",\"name\":\"f\",\"args\":\"\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1748\",\"name\":\"f\",\"args\":17.48},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1748\",\"name\":\"f\",\"args\":false},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1748\",\"name\":\"f\",\"args\":{\"x1748\":[3496]}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]}]" ])
   ;
   check "D1748 15 call inputs results"
     (slice1748 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"[1748]\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1748\"}}},{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1748\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1748\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1748\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1748\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/quicktime\",\"fileUri\":\"gs://b1748/v1748.mov\"}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"next1748\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1748\"}}]}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1748\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1748\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1748\"}}}]}]" ])
   ;
   check "D1748 16 tool content pending"
     (slice1748 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1748\",\"name\":\"f1748.g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"\",\"name\":\"f1748\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"\",\"name\":\"f1748\",\"response\":{\"name\":\"f1748\",\"content\":\"r1748\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1748\\nb1748\\nc1748\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"post1748\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1748\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1748\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"tail1748\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"audio/wav\",\"data\":\"eDE3NDg=\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1748\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1748\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1748\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1748\",\"thought\":true},{\"text\":\"t1748\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1748\"}]}]" ])
   ;
   check "D1748 17 result omit keep"
     (slice1748 128 136 =
      [
        "{\"temperature\":3.748}";
        "{\"temperature\":0.0}";
        "{\"topP\":1.748}";
        "{\"topK\":1748}";
        "{\"seed\":3496}";
        "{\"maxOutputTokens\":-1748}";
        "{\"frequencyPenalty\":0.0,\"presencePenalty\":-0.0}";
        "{\"stopSequences\":[]}" ])
   ;
   check "D1748 18 tool content order"
     (slice1748 136 144 =
      [
        "{\"stopSequences\":[\"1748\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":1748,\"includeThoughts\":true}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":3496,\"includeThoughts\":true,\"thinkingLevel\":\"high\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":65536,\"includeThoughts\":true,\"thinkingLevel\":\"medium1748\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"HIGH1748\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\" minimal \"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"1748\"}}";
        "{\"cachedContent\":\"\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}]}" ])
   ;
   check "D1748 19 gen temp top seed"
     (slice1748 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"serviceTier\":\"standard1748\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"serviceTier\":\"\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"labels\":{\"k1748\":\"v1748\",\"k1748\":\"w1748\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"safetySettings\":[1748]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"safetySettings\":\"1748\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"safetySettings\":false}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"s1748\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1748\",\"description\":\"d-f1748\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1748 20 gen budget level body"
     (slice1748 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1748\",\"description\":\"d-f1748\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1748\",\"description\":\"d-g1748\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"NONE\"}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1748\"}]}]}";
        "{\"maxOutputTokens\":1748,\"temperature\":17.48,\"topP\":-1.748,\"topK\":3496,\"seed\":-3496,\"stopSequences\":[\"\",\"x1748\"]}";
        "problem=invalid-request message=ia1748 status=400 code=FAILED_PRECONDITION body={\"error\":{\"message\":\"ia1748\",\"code\":400,\"status\":\"FAILED_PRECONDITION\"}} cause=-";
        "problem=auth message=ua1748 status=401 code=PERMISSION_DENIED body={\"error\":{\"message\":\"ua1748\",\"code\":401,\"status\":\"PERMISSION_DENIED\"}} cause=-";
        "problem=auth message=pd1748 status=403 code=PERMISSION_DENIED1748 body={\"error\":{\"message\":\"pd1748\",\"code\":403,\"status\":\"PERMISSION_DENIED1748\"}} cause=-";
        "problem=rate-limit message=rl1748 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"rl1748\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-" ])
   ;
   check "D1748 21 body tier labels safety"
     (slice1748 160 168 =
      [
        "problem=internal message=int1748 status=501 code=- body={\"error\":{\"message\":\"int1748\",\"code\":501}} cause=-";
        "problem=internal message=bg1748 status=503 code=- body={\"error\":{\"message\":\"bg1748\",\"code\":503}} cause=-";
        "problem=internal message=de1748 status=504 code=UNAVAILABLE body={\"error\":{\"message\":\"de1748\",\"code\":504,\"status\":\"UNAVAILABLE\"}} cause=-";
        "problem=invalid-request message=cc1748 status=404 code=- body={\"error\":{\"message\":\"cc1748\",\"code\":404}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"code\":400}} cause=-";
        "problem=unknown message=m1748 status=- code=400 body={\"error\":{\"message\":\"m1748\",\"code\":\"400\"}} cause=-";
        "problem=rate-limit message=m1748 status=429 code=- body={\"error\":{\"message\":\"m1748\",\"code\":429.9}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":true} cause=-" ])
   ;
   check "D1748 22 body system tools choice"
     (slice1748 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":null} cause=-";
        "problem=invalid-request message=m1748 status=400 code=- body={\"error\":{\"message\":\"m1748\",\"code\":400,\"details\":{\"x\":1748}}} cause=-";
        "problem=invalid-request message=m1748 status=400 code= body={\"error\":{\"message\":\"m1748\",\"code\":400,\"status\":\"\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=1748 cause=-";
        "tool-calls";
        "length";
        "content-filter";
        "unknown" ])
   ;
   check "D1748 23 error codes status"
     (slice1748 176 184 =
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
   check "D1748 24 error fields top"
     (slice1748 184 192 =
      [
        "SAFETY";
        "OTHER";
        "1748";
        "true";
        "true";
        "false";
        "false";
        "6/3/10" ])
   ;
   check "D1748 25 finish mapping terminal"
     (slice1748 192 200 =
      [
        "in=1748. out=- noncached=1748. cached=- reasoning=- total=1748. cost=- src=-";
        "in=- out=1748. noncached=- cached=- reasoning=- total=1748. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=1748. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1748. total=- cost=- src=-";
        "in=- out=- noncached=- cached=1748. reasoning=- total=- cost=- src=-";
        "in=3496. out=- noncached=3496. cached=- reasoning=- total=3496. cost=- src=-";
        "in=-3496. out=-1748. noncached=-3496. cached=- reasoning=- total=-5244. cost=- src=-";
        "in=1748.5 out=3496.5 noncached=1748.5 cached=- reasoning=- total=5245. cost=- src=-" ])
   ;
   check "D1748 26 filtered usage single"
     (slice1748 200 208 =
      [
        "in=1748. out=- noncached=1748. cached=- reasoning=- total=1748. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=-";
        "in=3496. out=- noncached=3496. cached=- reasoning=- total=3496. cost=- src=-";
        "in=3496. out=5244. noncached=0. cached=3496. reasoning=3496. total=1748. cost=17.48 src=provider";
        "None";
        "in=- out=1748. noncached=- cached=- reasoning=- total=1748. cost=2.748 src=provider";
        "in=1748. out=18. noncached=1748. cached=- reasoning=- total=1766. cost=- src=-";
        "in=3496. out=3. noncached=1748. cached=1748. reasoning=- total=3499. cost=- src=-" ])
   ;
   check "D1748 27 usage combos continued"
     (slice1748 208 216 =
      [
        "in=- out=- noncached=- cached=- reasoning=5244. total=- cost=- src=-";
        "in=1748. out=- noncached=1748. cached=- reasoning=- total=1748. cost=5.496 src=provider";
        "none";
        "-1748.";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1748 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[3] Tool_call c1748 f {\"x\":1748} native=None | Text_start text-0 | Text_delta text-0 post1748 native=None ;; finish: Ok[2] Text_end text-0 native=None | Finish tool-calls raw=STOP usage=None native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 t1748 native=google={\"thoughtSignature\":\"ts1748\"}";
        "Ok[2] Tool_call c1 f {\"y\":1748} native=None | Tool_call c2 g {} native=None" ])
   ;
   check "D1748 28 continued sum parser"
     (slice1748 216 224 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 t1748 native=google={\"thoughtSignature\":\"sig1748\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[1] Tool_call c1748 f 1748 native=None";
        "Ok[1] Tool_call c1748 f true native=None";
        "Ok[1] Tool_call c1748 f \"x1748\" native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call tool_GEN f {} native=None" ])
   ;
   check "D1748 29 parser calls args"
     (slice1748 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":1748,\"data\":\"AA1748\"}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=1748. out=- noncached=1748. cached=- reasoning=- total=1748. cost=- src=- native=None";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=SAFETY usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}" ])
   ;
   check "D1748 30 parser parts candidates"
     (slice1748 232 240 =
      [
        "Error problem=rate-limit message=m1748 status=429 code=RESOURCE_EXHAUSTED body={\"error\":{\"message\":\"m1748\",\"code\":429,\"status\":\"RESOURCE_EXHAUSTED\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1748 native=None";
        "Ok[3] Tool_call c1748 f {} native=google={\"thoughtSignature\":\"cs1748\"} | Text_start text-0 | Text_delta text-0 hi1748 native=None" ])
   ;
   check "D1748 31 seq next sse"
     (slice1748 240 248 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1748 native=None ;; Ok[0]  ;; finish: Ok[2] Text_end text-0 native=None | Finish content-filter raw=SAFETY usage=None native=None";
        "Ok[1] Tool_call c1748 f {} native=None ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1748 native=None";
        "Ok[0] ";
        "Ok[0] " ])
   ;
   check "D1748 32 sse seq text finish"
     (slice1748 248 256 =
      [
        "Error problem=internal message=m1748 status=500 code=- body={\"error\":{\"message\":\"m1748\",\"code\":500}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=in=1748. out=1. noncached=1748. cached=- reasoning=- total=1749. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1748 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1748 native=None";
        "Ok[1] Tool_call c1748 f {} native=google={\"thoughtSignature\":\"cs1748\"} ;; Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1748 native=google={\"thoughtSignature\":\"rs1748\"} ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1748\"} | Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1749 Ai_core four-hundred-thirteenth
     deep boundary remainder: rotation D1746
     Ai_core four-hundred-twelfth/D1747
     Provider_openai four-hundred-twelfth/D1748
     Provider_gemini four-hundred-twelfth, this
     Ai_core four-hundred-thirteenth, next
     D1750 Provider_openai four-hundred-thirteenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1746-D1748 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with four
     hundred and twelve prior faces still has
     a full remainder (167/256 values differ
     from D1746 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1746 with
     1749/3498 values (gen1749 flips 190/190
     gen575 pairs forward a->b, opposite D1746
     base direction, same base as D1743;
     pair142 reverse exception
     per D1746 state,
     pattern matched in normalized
     spelling value-preserving,
     illegal-backslash spelling absent
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/b/n/r/t/u/x,
     tier missing measured forward-noexc
     2, forward+single best 1 pair142,
     reverse-noexc 186,
     reverse+single best 185 pair0,
     forward-adjusted-noexc 1,
     forward-adjusted+single best 0
     pair142, unique zero tier fwd-adj+exc,
     no no-exception zero tier,
     see gen1749.py):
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
  (let module A1749 = Ai_core in
   let module M1749 = Ai_core.Media in
   let module C1749 = Ai_core.Cache_policy in
   let js1749 = Json.to_string in
   let parse1749 s1749 =
     match Json.parse s1749 with Ok j1749 -> j1749 | Error _ -> failwith s1749
   in
   let b1749 = string_of_bool in
   let mjs1749 =
     let rec go1749 = function
       | Message.Null -> "null"
       | Message.Bool x1749 -> string_of_bool x1749
       | Message.Int i1749 -> string_of_int i1749
       | Message.Float f1749 -> string_of_float f1749
       | Message.String s1749 -> "\"" ^ s1749 ^ "\""
       | Message.Array xs1749 ->
           "[" ^ String.concat "," (List.map go1749 xs1749) ^ "]"
       | Message.Object fs1749 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1749, v1749) -> "\"" ^ k1749 ^ "\":" ^ go1749 v1749) fs1749)
           ^ "}"
     in
     go1749
   in
   let fo1749 = function None -> "None" | Some f1749 -> string_of_float f1749 in
   let hex1749 s1749 =
     String.concat ""
       (List.init (String.length s1749)
          (fun i1749 -> Printf.sprintf "%02x" (Char.code s1749.[i1749])))
   in
   let collected1749 = ref [] in
   let p1749 _label1749 v1749 = collected1749 := v1749 :: !collected1749 in
  (
  (* token *)
  p1749 "sub zero neg" (fo1749 (A1749.subtract_tokens (Some 0.) (Some (-1749.))));
  p1749 "sub inf neginf" (fo1749 (A1749.subtract_tokens (Some neg_infinity) (Some infinity)));
  p1749 "sub nan" (fo1749 (A1749.subtract_tokens (Some nan) (Some nan)));
  p1749 "sub tiny" (fo1749 (A1749.subtract_tokens (Some 3498.) (Some 1749.5)));
  p1749 "sum frac pair" (fo1749 (A1749.sum_tokens [Some 1749.5; Some (-1749.5); None]));
  p1749 "sum big" (fo1749 (A1749.sum_tokens [Some (-1e308); Some (-1e308)]));
  p1749 "sum two none" (fo1749 (A1749.sum_tokens [None; None]));
  p1749 "sum cancel" (fo1749 (A1749.sum_tokens [Some 2.749; Some (-1.749); Some 3498.]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1749 "visible neg o" (string_of_float (A1749.visible_output_tokens (usage (Some 3498.) (Some 3498.))));
  p1749 "visible r half" (string_of_float (A1749.visible_output_tokens (usage (Some (-1749.)) (Some 0.))));
  p1749 "visible neg pos r" (string_of_float (A1749.visible_output_tokens (usage None None)));
  p1749 "visible none r" (string_of_float (A1749.visible_output_tokens (usage (Some 1749.) (Some (-3498.)))));
  (* tool result *)
  p1749 "trv text type" (js1749 (A1749.tool_result_value ~result_type:"error" (Json.String "e1749")));
  p1749 "trv default type" (js1749 (A1749.tool_result_value (Json.Array [Json.Number "1749"])));
  p1749 "trv empty type" (js1749 (A1749.tool_result_value ~result_type:"text" (Json.Bool false)));
  p1749 "trv caps error" (js1749 (A1749.tool_result_value ~result_type:"JSON" (Json.Object [])));
  List.iter (fun s -> p1749 ("is_trv2 "^s) (b1749 (A1749.is_tool_result_value (parse1749 s))))
    [{|{"type":"error","value":null}|}; {|{"type":"json","value":"1749"}|};
     {|{"type":"content","value":1749}|}; {|{"type":"content","value":[{"type":"file","uri":"u1749"}]}|};
     {|{"type":"content","value":[{"type":"text","text":null}]}|};
     {|{"type":true,"value":"x"}|};
     {|false|}; {|1749|}; {|{"type":"json"}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1749 ("san2 "^l) (hex1749 (A1749.sanitize_surrogates s)))
    [("f7","\xf7\x88\x98\xa0");("ed bf trunc2","\xed\xbf\xbf");("c2 80","\xc2\x80");
     ("e0 80 over","\xe0\x80\x80");("f4 8f max","\xf4\x8f\xbf\xbf");
     ("pair min","\xed\xa0\x80\xed\xb0\x80");("high high","a\xed\xa0\x80\xed\xa0\x80b");
     ("cr lf","x\r\ny1749");("vt esc","\x0b\x1b");("heart","\xe2\x9d\xa4")];
  p1749 "sanjson str top" (js1749 (A1749.sanitize_json (Json.String "a1749\xed\xb0\x80")));
  p1749 "sanjson key surrogate" (js1749 (A1749.sanitize_json (Json.Object [("k1749\xed\xa0\x80",Json.String "v1749")])));
  p1749 "sanjson nested arr" (js1749 (A1749.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1749",Json.Array [Json.Object [("c1749",Json.String "\xed\xb0\x801749")]])]])])));
  (* allow *)
  p1749 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1749.Allow.atom lor A1749.Allow.collection) (A1749.Allow.all land A1749.Allow.special) (A1749.Allow.bool land A1749.Allow.str) (lnot 1749) (A1749.Allow.infinity land A1749.Allow.neg_infinity) (A1749.Allow.arr lor A1749.Allow.obj) (A1749.Allow.num land A1749.Allow.bool) (A1749.Allow.str lor A1749.Allow.collection));
  (* repair *)
  List.iter (fun s -> p1749 ("repair2 "^String.escaped s) (String.escaped (A1749.repair_json s)))
    [{|{"i":1749,}|}; "{'j':3498}"; {|"\udc00\ud800"|}; {|"\u1749"|}; "\"a\bb\"";
     "[true,false,]"];
  (* parse_partial *)
  let pp ?allow s = try js1749 (match allow with None -> A1749.parse_partial s | Some a -> A1749.parse_partial ~allow:a s)
    with A1749.Partial_json m -> "Partial:"^m | A1749.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1749 ("pp2 "^String.escaped s) (pp s))
    ["0x1749"; "[1749,3498)"; {|{"a":1749)}|}; "\"x1749\"z"; "[1749:3498]"; "null1749"; "true1749"; "false1749";
     "[.1749]"; "+1749"; "1749e+"; ".1749"; "\"t1749"; "[1749,3498;]"; {|{'a':1749}|};
     "[1749e999]"; "\t[1749]\r"];
  p1749 "pp allow num str2" (pp ~allow:A1749.Allow.num "true");
  p1749 "pp allow str num2" (pp ~allow:A1749.Allow.str "null");
  p1749 "pp allow arr obj2" (pp ~allow:A1749.Allow.arr "{\"a\":1749}");
  p1749 "pp allow obj arr2" (pp ~allow:A1749.Allow.obj "\"s1749\"");
  p1749 "pp allow inf neg2" (pp ~allow:A1749.Allow.infinity "-Infinity");
  p1749 "pp allow neginf pos2" (pp ~allow:A1749.Allow.neg_infinity "Infinity");
  p1749 "pp allow zero arr2" (pp ~allow:0 "true");
  p1749 "pp allow atom arr2" (pp ~allow:A1749.Allow.atom "{\"a\":1749}");
  (* merge *)
  p1749 "merge patch scalar over obj" (js1749 (A1749.merge_json (parse1749 {|{"a":1749}|}) (parse1749 {|{"a":{"b":3498}}|})));
  p1749 "merge arr over arr" (js1749 (A1749.merge_json (parse1749 {|{"a":[1749]}|}) (parse1749 {|{"a":1749}|})));
  p1749 "merge empty obj patch" (js1749 (A1749.merge_json (parse1749 {|{"a":1749}|}) (parse1749 {|{}|})));
  p1749 "merge null base" (js1749 (A1749.merge_json Json.Null (parse1749 {|{"a":1749}|})));
  p1749 "merge deep keep sibling" (js1749 (A1749.merge_json (parse1749 {|{"a":{"b":1749,"c":3498}}|}) (parse1749 {|{"a":{"c":5247}}|})));
  p1749 "merge when in patch only" (js1749 (A1749.merge_json (parse1749 {|{"when":{"x":1749},"a":1749}|}) (parse1749 {|{"a":3498}|})));
  p1749 "merge num base obj patch" (js1749 (A1749.merge_json (Json.String "s1749") (parse1749 {|{"a":1749}|})));
  (* cost_matches *)
  let cm w facts = match A1749.cost_matches (parse1749 w) facts with None -> "None" | Some v -> b1749 v in
  p1749 "cm any empty2" (cm {|{"any":[]}|} []);
  p1749 "cm all both true" (cm {|{"all":[{"x":{"equals":1749}},{"y":{"equals":3498}}]}|} [("x",A1749.Fact_number 1749.);("y",A1749.Fact_number 1749.)]);
  p1749 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1749}},{"y":{"equals":3498}}]}|} [("y",A1749.Fact_number 3498.)]);
  p1749 "cm not missing" (cm {|{"not":{"x":{"equals":1749}}}|} [("x",A1749.Fact_number 1749.)]);
  p1749 "cm not scalar" (cm {|{"not":"x1749"}|} []);
  p1749 "cm gt inf bound" (cm {|{"x":{"gt":1e999}}|} [("x",A1749.Fact_number 1749.)]);
  p1749 "cm equals num vs str" (cm {|{"x":{"equals":1749}}|} [("x",A1749.Fact_string "1749")]);
  p1749 "cm in nums" (cm {|{"x":{"in":[1749,3498]}}|} [("x",A1749.Fact_number 3498.)]);
  p1749 "cm lt str bound" (cm {|{"x":{"lt":1749}}|} [("x",A1749.Fact_number 1749.)]);
  p1749 "cm gte eq bound" (cm {|{"x":{"gte":3498}}|} [("x",A1749.Fact_number 1749.)]);
  p1749 "cm lte over" (cm {|{"x":{"lte":3498}}|} [("x",A1749.Fact_number 3498.)]);
  p1749 "cm unknown key cond" (cm {|{"x":{"neq":1749}}|} [("x",A1749.Fact_number 3498.)]);
  (* override/factor *)
  p1749 "override overrides null" (js1749 (A1749.cost_override (parse1749 {|{"price":1749,"overrides":null}|}) []));
  p1749 "override string item" (js1749 (A1749.cost_override (parse1749 {|{"price":1749,"overrides":["x1749"]}|}) []));
  p1749 "override no when match" (js1749 (A1749.cost_override (parse1749 {|{"price":1749,"overrides":[{"when":{"x":{"equals":1}},"price":3498},{"price":5247}]}|}) []));
  p1749 "override when missing fact" (js1749 (A1749.cost_override (parse1749 {|{"price":1749,"overrides":[{"when":{"x":{"equals":1749}},"price":3498},{"price":5247}]}|}) []));
  let cf f path = string_of_float (A1749.cost_factor_at (parse1749 f) path) in
  p1749 "cf bool leaf" (cf {|{"a":null}|} ["a"]);
  p1749 "cf deep num" (cf {|{"a":{"b":3498}}|} ["a";"b"]);
  p1749 "cf scalar mid path" (cf {|{"a":1749}|} ["a";"b"]);
  p1749 "cf numeric string" (cf {|{"a":"x1749"}|} ["a"]);
  p1749 "cf empty path obj" (cf {|1749|} []);
  p1749 "cf arr leaf" (cf {|{"a":[1749,3498]}|} ["a";"0"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1749.estimate_cost (parse1749 cost) u facts) in
  let u = A1749.empty_cost_usage in
  p1749 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 3498.; cache_read_input_tokens=Some 3498.} []);
  p1749 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 0.} []);
  p1749 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 1749.; reasoning_tokens=Some 3498.} []);
  p1749 "est websearch zero" (est {|{"webSearch":{"price":1749}}|} {u with web_searches=Some 2.} []);
  p1749 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1749}]}|}
    {u with input_tokens=Some 1749.} [("x",A1749.Fact_number 1.)]);
  p1749 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1749}}}|} {u with media=[("audio","input",[("seconds",3498.)])]} []);
  p1749 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 1749000.; input_tokens=Some 3498.} []);
  p1749 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some infinity} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1749.Fact_string s->s|A1749.Fact_number n->string_of_float n|A1749.Fact_bool x->b1749 x))
    (A1749.cost_facts ~usage:usg ~body:(parse1749 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1749 "facts tier string" (facts {|{"service_tier":"flex1749","speed":"fast1749"}|} Turn.empty_usage None);
  p1749 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1h"));
  p1749 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 3498.; cacheReadInputTokens=Some 3498.} None);
  p1749 "trim no slash" (String.escaped (A1749.trim_base_url "http://h1749/api/"));
  p1749 "trim empty" (String.escaped (A1749.trim_base_url "/"));
  p1749 "encode reserved" (A1749.encode_uri_component "a+b=c&d");
  p1749 "encode tilde bang" (A1749.encode_uri_component "!1749*()");
  p1749 "encode space pct" (A1749.encode_uri_component "x@y:z1749");
  List.iter (fun s -> p1749 ("valid2 "^s) (b1749 (A1749.valid_url s)))
    ["http://h1749:80/x"; "wss://h/x1749"; "https://h/%2"; "http://h1749-";
     "https://h/p#1749"; "http://[::1]"; "http://h:0"; "http://.h1749"];
  p1749 "query append second" (A1749.apply_query "http://h/p#frag" [("z",["1749"])]);
  p1749 "query empty val" (A1749.apply_query "http://h/p?b=0" [("b",[""])]);
  p1749 "query dup keys list" (A1749.apply_query "http://h/p?a=0" [("a",["1749";"3498"])]);
  p1749 "query multi vals2" (A1749.apply_query "http://h/p" [("a",[]);("b",["1749"])]);
  p1749 "render slash path" (match A1749.endpoint_render ~base_url:"http://h/api/" ~path:"v1749" () with Ok s->s|Error e->e);
  p1749 "render query list" (match A1749.endpoint_render ~base_url:"http://h/" ~path:"/v1749" ~query:[("a",[])] () with Ok s->s|Error e->e);
  p1749 "render no base path" (match A1749.endpoint_render ~base_url:"" ~path:"/v1749" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1749.history_message = { role; content } in
  let call id name ns pe = A1749.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1749.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1749.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1749.History_text t -> "text:"^t | A1749.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1749.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1749 r.result | A1749.History_file j -> "file:"^js1749 j) m.content)^"]") msgs) in
  let txt v = parse1749 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1749 "norm call result same msg" (show (A1749.normalize_tool_history [msg "assistant" [A1749.History_text "first1749"]; msg "assistant" [call "c1749" "f1749" None false];
    msg "tool" [res "c1749" "f1749" None false (txt "ok1749")]]));
  p1749 "norm pe call only" (show (A1749.normalize_tool_history [msg "assistant" [call "1749" "h1749" (Some "ns1749") true]; msg "tool" [res "1749" "h1749" (Some "ns1749") true (txt "ok1749")]]));
  p1749 "norm dup result" (show (A1749.normalize_tool_history [msg "assistant" [call "1749" "f" None false; call "3498" "g" None true];
    msg "tool" [res "1749" "f" None false (txt "a1749"); res "3498" "g" None true (txt "dup1749")]]));
  p1749 "norm system only" (show (A1749.normalize_tool_history [msg "system" [A1749.History_text "dev1749"]]));
  p1749 "norm file part" (show (A1749.normalize_tool_history [msg "user" [A1749.History_file (parse1749 {|{"uri":"u1749.png","mime":"image/png"}|})]]));
  p1749 "norm ns mismatch" (show (A1749.normalize_tool_history [msg "assistant" [call "1749" "f" (Some "a1749") false];
    msg "tool" [res "1749" "f" None false (txt "x1749")]]));
  p1749 "norm assistant mid" (show (A1749.normalize_tool_history [msg "assistant" [A1749.History_text "mid1749"]; msg "tool" [res "1749" "f" None false (txt "x1749")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1749.Fold_text t -> "T:"^t.text | A1749.Fold_reasoning r -> "R:"^r.text
    | A1749.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1749.Fold_tool_result r -> "Res:"^r.id
    | A1749.Fold_compaction c -> "Comp:"^c.provider) (A1749.fold_content st)) in
  let fold evs = let st = A1749.fold_empty () in List.iter (fun e -> ignore (A1749.fold_reduce st e)) evs; st in
  p1749 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1749";text="a1749";native=None};
    Turn.Reasoning_delta{id="3498";text="r1749";native=None}; Turn.Text_delta{id="1749";text="b1749";native=None}]));
  p1749 "fold complete stop" (match A1749.fold_complete (fold [Turn.Text_delta{id="1";text="yo1749";native=None};
    Turn.Text_delta{id="1";text="more1749";native=None}]) with Some _ -> "some" | None -> "none");
  p1749 "fold partial reasoning" (match A1749.partial_of_fold (fold [Turn.Reasoning_delta{id="1749";text="part1749";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1749 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1749a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1749b";name="g1749";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1749.fold_tool_call) -> c.id) (A1749.fold_tool_calls st)));
  p1749 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=None;native=None}]));
  p1749 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=None;native=None}; Turn.Text_delta{id="1";text="b1749";native=None}]));
  p1749 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=None;native=None}]));
  (* secret/auth *)
  let module Au1749 = A1749.Auth in
  p1749 "secret placeholder2" (b1749 (A1749.Secret.is_placeholder (A1749.Secret.make "placeholder1749")) ^ b1749 (A1749.Secret.is_placeholder (A1749.Secret.make ""))
    ^ A1749.Secret.to_string (A1749.Secret.make "sk-1749") ^ js1749 (A1749.Secret.to_json (A1749.Secret.make "sk-1749")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1749.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1749 "auth get header exact" (match Au1749.get_header [("X-A","1749");("x-a","3498")] "x-a" with Some v -> v | None -> "none");
  p1749 "auth set replace dup" (hdrs (Au1749.set_header [("X-A","1749");("x-a","3498")] "X-A" "5247"));
  p1749 "auth remove exact" (hdrs (Au1749.remove_header [("X-A","1749");("X-B","3498")] "x-b"));
  p1749 "auth bearer value" (apply (Au1749.bearer "tok1749") []);
  p1749 "auth header empty name" (apply (Au1749.header "X-1749" "") []);
  p1749 "auth api_key env first" (apply (Au1749.from_authentication ~env:(fun n -> if n="K2" then Some "v1749" else None) (Au1749.api_key ["K1";"K2"]) None) []);
  p1749 "auth api_key env none" (apply (Au1749.from_authentication ~env:(fun _ -> Some "env1749") (Au1749.api_key ["K1749"]) None) []);
  p1749 "auth api_key explicit none" (apply (Au1749.from_authentication ~env:(fun _ -> Some "env1749") (Au1749.api_key ["K"]) (Some (Some "tok1749"))) []);
  p1749 "auth custom error" (apply (Au1749.custom (fun hs -> Ok hs)) [("a1749","b1749")]);
  p1749 "auth and_then both ok" (apply (Au1749.and_then (Au1749.header "a" "1749") (Au1749.header "a" "3498")) []);
  p1749 "auth or_else second" (apply (Au1749.or_else (Au1749.custom (fun _ -> Error (Au1749.missing "x1749"))) (Au1749.header "c" "3498")) []);
  p1749 "auth to_ai_error named" (let (t,m) = Au1749.to_ai_error (Au1749.missing "K1749") in t^":"^m);
  p1749 "auth config env set" (apply (Au1749.credential_bearer (Au1749.config ~env:(fun _ -> Some "env1749") "K1749")) []);
  (* media *)
  p1749 "kind forms4" (String.concat "," (List.map M1749.kind_of ["image/webp";"audio/wav";"video/webm";"application/json";"text/html";"IMAGE/PNG"]));
  List.iter (fun (l,s) -> p1749 ("detect2 "^l) (match M1749.detect_media_type s with Some t -> t | None -> "none"))
    [("gif87","GIF87a");("riff wave","RIFF\x00\x00\x00\x00WAVE");("pdf1749","%PDF-2.0");
     ("jpeg sig","\xff\xd8\xff");("ogg sig","OggS")];
  List.iter (fun s -> p1749 ("ext2 "^s) (match M1749.media_type_extension s with Some t -> t | None -> "none"))
    ["image/png";"audio/wav";"video/webm";"text/plain";"image/gif"];
  p1749 "filetype upper ext" (match M1749.file_media_type "junk1749" "photo1749.PNG" with Some t -> t | None -> "none");
  p1749 "filetype dotfile" (match M1749.file_media_type "junk1749" "noext1749" with Some t -> t | None -> "none");
  let asset a = a.M1749.media_type ^ "|" ^ (match a.M1749.source with M1749.Bytes r -> "bytes:"^hex1749 r.data | M1749.Base64 r -> "b64:"^r.data | M1749.Url r -> "url:"^r.url | M1749.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1749.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1749 ("dataurl4 "^s) (tryasset (fun () -> M1749.from_data_url s)))
    ["data:image/gif;base64,R0lG"; "data:video/mp4;base64,AAAA";
     "data:image/png;base64,QQ=="; "data:;base64,QQ=="];
  p1749 "parse data url b64" (match M1749.parse_data_url "data:image/gif;base64,R0lG" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1749 ("isb64d "^String.escaped s) (b1749 (M1749.is_base64 s)))
    ["QQ"; "QUE"; "QUJDRA=="; "QQ== "; "-_8="];
  List.iter (fun s -> p1749 ("decodeheadd "^String.escaped s) (hex1749 (M1749.base64_decode_head s)))
    ["/w=="; "//8="; "QUJDRA"; ""];
  p1749 "b64 encode3" (String.concat "," (List.map M1749.base64_encode [""; "a"; "ab"; "\x00\x01"; "3498"]));
  p1749 "make string url" (tryasset (fun () -> M1749.make (M1749.String_input "https://h/x1749.jpg")));
  p1749 "make bytes png" (tryasset (fun () -> M1749.make (M1749.Bytes_input "GIF89a1749")));
  p1749 "image data url" (tryasset (fun () -> M1749.image (M1749.String_input "https://h/x1749.mp4")));
  p1749 "inline bytes2" (match M1749.inline (M1749.bytes ~media_type:"image/png" "\x89PNG") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1749 "inline url" (match M1749.inline (M1749.url ~media_type:"video/mp4" "https://h/i1749.mp4") with Some _ -> "some" | None -> "none");
  p1749 "is_image forms2" (String.concat "," (List.map (fun mt -> b1749 (M1749.is_image_asset (M1749.url ~media_type:mt "http://h")))
    ["image/webp";"audio/mpeg";"image/svg+xml";"application/pdf"]));
  p1749 "source b64 json" (js1749 (M1749.source_to_json (M1749.Base64 {data="QQ==";media_type="image/gif"})));
  p1749 "source ref json" (js1749 (M1749.source_to_json (M1749.Ref {provider="openai";id="f1749";media_type=Some "image/png"})));
  p1749 "source of json ref" (match M1749.source_of_json (parse1749 {|{"type":"url","url":"https://h/z1749.png"}|}) with Some s -> js1749 (M1749.source_to_json s) | None -> "none");
  p1749 "asset json plain" (js1749 (M1749.asset_to_json (M1749.bytes ~media_type:"image/gif" "GIF89a")));
  p1749 "local https ok" (match M1749.local_file_rejection (M1749.url "file:///tmp/x1749.png") with Some m -> m | None -> "none");
  p1749 "expires set" (fo1749 (M1749.expires_at (M1749.url ~expires_at:1749. "https://h/x")));
  p1749 "from tool file https" (asset (M1749.from_tool_file ~uri:"https://h/t1749.mp3" ~mime:"audio/mpeg"));
  (* cache *)
  let expl e = match e with C1749.No_explicit -> "none" | C1749.Explicit_all -> "all" | C1749.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1749 ("gateway4 "^s) (expl (C1749.gateway_cache s)))
    ["anthropic/claude-1749"; "azure/gpt-1749"; "vertex/gemini-1749"; "cohere/x1749"; "xai/x1749"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1749.r_tools r.C1749.r_system
    (match r.C1749.r_messages with None -> "none" | Some C1749.Latest_user_message -> "user" | Some C1749.Latest_assistant -> "asst" | Some (C1749.Tail n) -> "tail"^string_of_int n) in
  p1749 "resolve object tail" (resolved (C1749.resolve (Some (C1749.Object {tools=Some true;system=Some true;messages=Some (Some (C1749.Tail 0));ttl=Some "1h"}))));
  p1749 "resolve object none-msg" (resolved (C1749.resolve (Some (C1749.Object {tools=Some true;system=Some true;messages=Some (Some C1749.Latest_assistant);ttl=Some "24h"}))));
  p1749 "resolve absent" (resolved (C1749.resolve None));
  p1749 "select no-explicit auto" (resolved (C1749.select_policy C1749.No_explicit None));
  p1749 "select targets auto2" (resolved (C1749.select_policy (C1749.Explicit_targets {targets=["system"];max_breakpoints=Some 1}) None));
  let part kind cache : C1749.part = { kind; cache } in
  let hint ttl : C1749.hint = { ttl } in
  let req tools system messages cache explicit : C1749.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1749:C1749.part) = p1749.kind^(match p1749.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1749.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1749.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1749.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1749.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1749.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1749.messages)^"]" in
  let msgc role kinds : C1749.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1749 "cache auto tools sys" (showreq (C1749.apply (req [C1749.Tool{name="b1749";cache=None};C1749.Namespace{name="ns1749";tools=[C1749.Tool{name="a1749";cache=None}]}]
    [part "text" None] [msgc "user" ["text"]; msgc "assistant" ["text"]] (Some C1749.Auto) C1749.Explicit_all)));
  p1749 "cache manual tool hint2" (showreq (C1749.with_manual (req [C1749.Tool{name="t1749";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1749.Explicit_all)
    {C1749.tool_hints=[];system_hints=[(0,hint (Some "1h"))];message_hints=[((0,1),hint None)]}));
  p1749 "cache manual mixed oob" (showreq (C1749.with_manual (req [] [] [] None C1749.Explicit_all)
    {C1749.tool_hints=[(-1,hint None)];system_hints=[(1749,hint None)];message_hints=[((0,1749),hint None)]}));
  p1749 "breakpoints cap0" (let bp = C1749.new_breakpoints ~cap:0 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1749.max_breakpoints);
  p1749 "cache control hint5m" (let bp = C1749.new_breakpoints () in
    match C1749.cache_control bp (Some (hint (Some "5m"))) with Some j -> mjs1749 j | None -> "none");
  p1749 "cache control drain" (let bp = C1749.new_breakpoints ~cap:2 () in
    let first = C1749.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1749.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1749 "places none policy" (b1749 (C1749.places_markers (req [] [] [] None C1749.No_explicit)));
  p1749 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1749 v) (C1749.openai_ttl_fields C1749.Explicit_all (Some (C1749.Object {tools=None;system=None;messages=None;ttl=Some "1h"})))));
  p1749 "manual of applied2" (let r = C1749.apply (req [C1749.Tool{name="t1749";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1749.Auto) C1749.Explicit_all) in
    let m = C1749.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1749 "partial to json2" (js1749 (A1749.partial_to_json {A1749.text=""}));
  p1749 "partial of json text" (match A1749.partial_of_json (parse1749 {|{"text":"hi1749"}|}) with Some x -> x.text | None -> "none");
  p1749 "partial of json scalar" (match A1749.partial_of_json (parse1749 {|{"text":1749}|}) with Some x -> x.text | None -> "none");
  p1749 "with partial set" (let e = {A1749.reason_tag="Y1749";message="m1749";partial=None} in
    match (A1749.with_partial e (Some {A1749.text=""})).partial with Some x -> x.text | None -> "none");
  p1749 "with partial keep" (let e = {A1749.reason_tag="Y1749";message="m1749";partial=Some {A1749.text=""}} in
    match (A1749.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1749 = A1749.Extraction in
  p1749 "ext consts2" (E1749.provider ^ "|" ^ E1749.route_name ^ "|" ^ string_of_int (List.length E1749.answer_types));
  p1749 "ext endpoint plain" (E1749.endpoint_path "/a/b1749/" ^ "|" ^ E1749.endpoint_path "");
  p1749 "ext body plain" (js1749 (E1749.body ~model_id:"m1749" ~input:"" ~fields:[] ()));
  p1749 "ext validate bogus" (match E1749.validate_fields [("f1749", parse1749 {|{"type":"bogus1749"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1749 "ext is answer3" (String.concat "," (List.map (fun t -> b1749 (E1749.is_answer_type t)) ["boolean";"estimate";"bogus1749";""]));
  let dec t s = match E1749.decode_answer t (parse1749 s) with Ok j -> js1749 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1749 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":1749}|}); ("number",{|{"value":"1749"}|});
     ("date",{|{"value":1749}|}); ("list",{|{"value":"x1749"}|});
     ("estimate",{|{}|}); ("boolean",{|{"value":"true"}|})];
  let resp fields env = match E1749.decode_response ~fields (parse1749 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1749 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1749 u.inputTokens^"/"^fo1749 u.outputTokens^"/"^fo1749 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1749 "ext resp two fields" (resp [("f",parse1749 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1749"}}}}|});
  p1749 "ext resp extra answer" (resp [("f",parse1749 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":1749}}}}|});
  p1749 "ext resp empty env" (resp [("f",parse1749 {|{"type":"text"}|})] {|{"result":{}}|});
  (* compaction *)
  let module Cp1749 = A1749.Compaction in
  p1749 "comp part full" (match Cp1749.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1749");("encrypted",Message.String "enc1749")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1749 "comp part summary only2" (match Cp1749.part_of_json (Message.Object [("type",Message.String "text");("provider",Message.String "p1749")]) with
    Some c -> c.provider | None -> "none");
  p1749 "comp part null" (match Cp1749.part_of_json (Message.Array []) with
    Some _ -> "some" | None -> "none");
  p1749 "comp resp with usage" (match Cp1749.response_of_json (Message.Object [("replacement",Message.Array []);("usage",Message.Null)]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1749 (u <> None) | None -> "none");
  p1749 "comp resp scalar" (match Cp1749.response_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1749 "comp can forms2" (String.concat "," (List.map (fun m -> b1749 (Cp1749.can_compact ?mechanism:m Cp1749.no_compact_api))
    [Some "endpoint"; Some "trigger1749"; Some ""]));
  p1749 "comp unsupported trigger2" (match Cp1749.unsupported_compaction ~provider:"p1749" ~route:"r1749" ~mechanism:"endpoint1749" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1749 "comp unsupported endpoint2" (match Cp1749.unsupported_compaction ~provider:"p1749" ~route:"r1749" ~mechanism:"" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1749 = A1749.Request_encoding in
  p1749 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1749.of_string s with Some e -> Re1749.to_string e | None -> "none")
    ["GZIP";"Zstd";"br";"identity"]));
  p1749 "enc threshold2" (string_of_int (Re1749.fast_gzip_threshold / 1749));
  p1749 "enc headers gzip" (let (hs, body) = Re1749.headers ~encoding:Re1749.Zstd "hi1749" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1749 "enc compress small" (match Re1749.compress "x1749" (Some Re1749.Gzip) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1749 "enc compress none enc" (match Re1749.compress "x1749" (Some Re1749.None_encoding) with Some _ -> "some" | None -> "none");
  p1749 "enc decompress plain" (match Re1749.decompress Re1749.Gzip "not-gzip1749" with Some s -> s | None -> "none");
  (* route *)
  let module R1749 = A1749.Route_adapter in
  let proto : (Json.t, string, int) R1749.protocol = { id="p1749";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1749.http ~name:"n1749" ~kind:"k1749" ~protocol:proto ~path:"v1749" in
  let model = { R1749.id="m1749"; provider="prov1749"; api } in
  let reqh = R1749.request ~model:{model with api=R1749.with_base_url api "http://h/base1749/"} ~prompt:"hi1749" in
  p1749 "route compile slash" (match R1749.compile reqh with Ok pr -> pr.url ^ " " ^ js1749 pr.body | Error e -> e.message);
  p1749 "route terminal ok" (match R1749.require_terminal ~route:"r1749"
      [Turn.Text_delta{id="1";text="hi1749";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1749 "route terminal no finish" (match R1749.require_terminal ~route:"r1749"
      [Turn.Text_delta{id="1";text="hi1749";native=None}; Turn.Text_delta{id="2";text="more1749";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1749 "route stream empty" (match R1749.stream ~send:(fun ~url:_ ~body:_ -> "") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1749 "route generate finish2" (match R1749.generate ~send:(fun ~url:_ ~body:_ -> "a1749\nb1749\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1749 = List.rev !collected1749 in
   let slice1749 a1749 b1749 =
     List.filteri (fun i1749 _ -> i1749 >= a1749 && i1749 < b1749) all1749
   in
   check "D1749 1 token sub sum"
     (slice1749 0 8 =
      [
        "1749.";
        "0.";
        "nan";
        "1748.5";
        "0.";
        "-inf";
        "None";
        "3499." ])
   ;
   check "D1749 2 visible tool-result"
     (slice1749 8 16 =
      [
        "0.";
        "0.";
        "0.";
        "5247.";
        "{\"type\":\"error\",\"value\":\"e1749\"}";
        "{\"type\":\"json\",\"value\":[1749]}";
        "{\"type\":\"text\",\"value\":false}";
        "{\"type\":\"JSON\",\"value\":{}}" ])
   ;
   check "D1749 3 is-value sanitize"
     (slice1749 16 24 =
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
   check "D1749 4 sanitize json allow repair"
     (slice1749 24 32 =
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
   check "D1749 5 repair parse-partial"
     (slice1749 32 40 =
      [
        "780d0a7931373439";
        "0b1b";
        "e29da4";
        "\"a1749\239\191\189\"";
        "{\"k1749\239\191\189\":\"v1749\"}";
        "{\"a\":[{\"b1749\":[{\"c1749\":\"\239\191\1891749\"}]}]}";
        "511 496 0 -1750 0 12 0 13";
        "{\\\"i\\\":1749,}" ])
   ;
   check "D1749 6 parse-partial shapes"
     (slice1749 40 48 =
      [
        "{'j':3498}";
        "\\\"\\\\udc00\\\\ud800\\\"";
        "\\\"\\\\u1749\\\"";
        "\\\"a\\\\u0008b\\\"";
        "[true,false,]";
        "Malformed:invalid number at position 0";
        "[1749]";
        "{}" ])
   ;
   check "D1749 7 parse-partial allow merge"
     (slice1749 48 56 =
      [
        "\"x1749\"";
        "[]";
        "null";
        "true";
        "false";
        "[]";
        "Malformed:invalid number at position 0";
        "1749" ])
   ;
   check "D1749 8 merge cost-matches"
     (slice1749 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"t1749\"";
        "[1749]";
        "{}";
        "[1749e999]";
        "[1749]";
        "true";
        "null" ])
   ;
   check "D1749 9 cost-matches ops"
     (slice1749 64 72 =
      [
        "{\"a\":1749}";
        "\"s1749\"";
        "-Infinity";
        "Infinity";
        "true";
        "{\"a\":1749}";
        "{\"a\":{\"b\":3498}}";
        "{\"a\":1749}" ])
   ;
   check "D1749 10 override factor"
     (slice1749 72 80 =
      [
        "{\"a\":1749}";
        "{\"a\":1749}";
        "{\"a\":{\"b\":1749,\"c\":5247}}";
        "{\"when\":{\"x\":1749},\"a\":3498}";
        "{\"a\":1749}";
        "false";
        "false";
        "None" ])
   ;
   check "D1749 11 factor estimate"
     (slice1749 80 88 =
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
   check "D1749 12 estimate facts trim encode"
     (slice1749 88 96 =
      [
        "false";
        "{\"price\":1749,\"overrides\":null}";
        "{\"price\":1749,\"overrides\":[\"x1749\"]}";
        "{\"price\":1749,\"overrides\":[{\"when\":{\"x\":{\"equals\":1}},\"price\":3498},{\"price\":5247}]}";
        "{\"price\":1749,\"overrides\":[{\"when\":{\"x\":{\"equals\":1749}},\"price\":3498},{\"price\":5247}]}";
        "1.";
        "3498.";
        "1749." ])
   ;
   check "D1749 13 encode valid-url"
     (slice1749 96 104 =
      [
        "1.";
        "1749.";
        "1.";
        "0.";
        "0.";
        "3498.";
        "3.498";
        "3498." ])
   ;
   check "D1749 14 valid-url query endpoint"
     (slice1749 104 112 =
      [
        "6118002.";
        "1749.";
        "inf";
        "serviceTier=flex1749,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=3498.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1749/api";
        "" ])
   ;
   check "D1749 15 endpoint normalize"
     (slice1749 112 120 =
      [
        "a%2Bb%3Dc%26d";
        "!1749*()";
        "x%40y%3Az1749";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1749 16 normalize fold"
     (slice1749 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p#frag?z=1749";
        "http://h/p?b=";
        "http://h/p?a=1749&a=3498";
        "http://h/p?b=1749";
        "http://h/apiv1749" ])
   ;
   check "D1749 17 fold secret auth"
     (slice1749 128 136 =
      [
        "http://h/v1749?";
        "InvalidRequest: Invalid request URL: /v1749";
        "assistant:[text:first1749] | assistant:[call:c1749/f1749] | tool:[res:c1749/f1749={\"type\":\"text\",\"value\":\"ok1749\"}]";
        "assistant:[call:1749/h1749] | tool:[res:1749/h1749={\"type\":\"text\",\"value\":\"ok1749\"}]";
        "assistant:[call:1749/f,call:3498/g] | tool:[res:1749/f={\"type\":\"text\",\"value\":\"a1749\"},res:3498/g={\"type\":\"text\",\"value\":\"dup1749\"}]";
        "system:[text:dev1749]";
        "user:[file:{\"uri\":\"u1749.png\",\"mime\":\"image/png\"}]";
        "assistant:[call:1749/f] | tool:[res:1749/f={\"type\":\"text\",\"value\":\"x1749\"}]" ])
   ;
   check "D1749 18 auth headers api-key"
     (slice1749 136 144 =
      [
        "assistant:[text:mid1749] | tool:[res:1749/f={\"type\":\"text\",\"value\":\"x1749\"}]";
        "T:a1749b1749,R:r1749";
        "none";
        "None";
        "t1749a,t1749b";
        "";
        "T:ab1749";
        "R:r" ])
   ;
   check "D1749 19 auth custom media kind"
     (slice1749 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1749";
        "x-a=5247";
        "X-A=1749";
        "Ok authorization=Bearer tok1749";
        "Err value:Missing auth credential: value";
        "Ok authorization=Bearer v1749";
        "Ok authorization=Bearer env1749" ])
   ;
   check "D1749 20 media detect extension"
     (slice1749 152 160 =
      [
        "Ok authorization=Bearer tok1749";
        "Ok a1749=b1749";
        "Ok a=3498";
        "Ok c=3498";
        "Authentication:Missing auth credential: K1749";
        "Ok authorization=Bearer env1749";
        "image,audio,video,other,document,image";
        "image/gif" ])
   ;
   check "D1749 21 media data-url base64"
     (slice1749 160 168 =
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
   check "D1749 22 base64 make inline"
     (slice1749 168 176 =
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
   check "D1749 23 inline source asset"
     (slice1749 176 184 =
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
   check "D1749 24 asset gateway resolve"
     (slice1749 184 192 =
      [
        "";
        ",YQ==,YWI=,AAE=,MzQ5OA==";
        "application/octet-stream|url:https://h/x1749.jpg";
        "image/gif|bytes:47494638396131373439";
        "application/octet-stream|url:https://h/x1749.mp4";
        "image/png|iVBORw==|data:image/png;base64,iVBORw==";
        "none";
        "true,false,true,false" ])
   ;
   check "D1749 25 resolve select cache"
     (slice1749 192 200 =
      [
        "{\"type\":\"base64\",\"data\":\"QQ==\",\"mediaType\":\"image/gif\"}";
        "{\"type\":\"ref\",\"provider\":\"openai\",\"id\":\"f1749\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/z1749.png\"}";
        "{\"source\":{\"type\":\"bytes\",\"data\":\"R0lGODlh\",\"mediaType\":\"image/gif\"}}";
        "local files cannot be sent by reference; read them with ai.file(path)";
        "1749.";
        "audio/mpeg|url:https://h/t1749.mp3";
        "all" ])
   ;
   check "D1749 26 cache manual breakpoints"
     (slice1749 200 208 =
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
   check "D1749 27 breakpoints places partial"
     (slice1749 208 216 =
      [
        "false true none";
        "tools[b1749,ns1749(1)] sys[text*] msgs[user:text,assistant:text*]";
        "tools[t1749] sys[text*] msgs[user:text+text*]";
        "tools[] sys[] msgs[]";
        "0 0 4";
        "{\"type\":\"ephemeral\",\"ttl\":\"5m\"}";
        "none/none";
        "false" ])
   ;
   check "D1749 28 partial extraction"
     (slice1749 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"\"}";
        "hi1749";
        "none";
        "";
        "";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1749 29 extraction decode response"
     (slice1749 224 232 =
      [
        "//a/b1749/|/";
        "{\"model\":\"m1749\",\"state\":\"\",\"fields\":{}}";
        "ok";
        "false,true,false,false";
        "Error";
        "Error";
        "Error";
        "Error" ])
   ;
   check "D1749 30 compaction encoding"
     (slice1749 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1749\"} usage=none";
        "Err InvalidOutput:Cloudflare Run returned an invalid answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1749/-";
        "none";
        "none" ])
   ;
   check "D1749 31 encoding route"
     (slice1749 240 248 =
      [
        "0/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: endpoint1749";
        "Unknown compaction mechanism: ";
        "none,none,none,none";
        "1199";
        "content-type=application/json,content-encoding=zstd|19" ])
   ;
   check "D1749 32 route terminal stream"
     (slice1749 248 256 =
      [
        "25";
        "none";
        "none";
        "http://h/base1749/v1749 {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "Provider:The provider response ended unexpectedly.";
        "ok parts=1" ]))
  ;
  (* D1750 Provider_openai four-hundred-thirteenth
     deep boundary remainder: rotation D1747
     Provider_openai four-hundred-twelfth/D1748
     Provider_gemini four-hundred-twelfth/D1749
     Ai_core four-hundred-thirteenth, this
     Provider_openai four-hundred-thirteenth, next
     D1751 Provider_gemini four-hundred-thirteenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1747-D1749 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004 lines with
     four hundred and twelve prior faces still has
     a full remainder (160/256 values differ
     from D1747 after rotation normalization,
     generic-numeric 138/256), so no fallback.
     Pins flipped spellings/shapes vs D1747 with
     1750/3500 values (gen1750 flips 255/255
     gen576 pairs reverse b->a, same base
     direction as D1744, opposite D1747;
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
     see gen1750.py):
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
     (per-label detail in body1750.inc /
     labels1750.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module P1750 = Provider_openai in
  let js1750 = P1750.json_to_string in
  let obj1750 f1750 = Message.Object f1750 in
  let str1750 s1750 = Message.String s1750 in
  let so1750 = function None -> "None" | Some s1750 -> "Some " ^ s1750 in
  let fo1750 = function
    | None -> "None" | Some f1750 -> "Some " ^ string_of_float f1750 in
  let io1750 = function
    | None -> "None" | Some i1750 -> "Some " ^ string_of_int i1750 in
  let b1750 = string_of_bool in
  let req1750 ?(provider1750 = "openai") ?(base_url1750 = "")
      ?(model1750 = "m1750") msgs1750 =
    { (P1750.default_request ~provider:provider1750 ~model:model1750 msgs1750)
      with P1750.base_url = base_url1750 } in
  let err1750 (e1750 : P1750.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1750.problem e1750.message (io1750 e1750.status) (so1750 e1750.code)
      (so1750 e1750.body)
      (match e1750.http with
       | None -> "None"
       | Some h1750 ->
           h1750.Provider_error.url ^ "/" ^ string_of_int h1750.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1750, v1750) -> k1750 ^ "=" ^ v1750) h1750.headers))
      (io1750 e1750.retry_after_ms) (so1750 e1750.cause) in
  let usage1750 = function
    | None -> "None"
    | Some (u1750 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1750 u1750.inputTokens) (fo1750 u1750.outputTokens)
          (fo1750 u1750.nonCachedInputTokens) (fo1750 u1750.cacheReadInputTokens)
          (fo1750 u1750.cacheWriteInputTokens) (fo1750 u1750.reasoningTokens)
          (fo1750 u1750.totalTokens) (fo1750 u1750.cost_usd)
          (match u1750.cost_source with None -> "-" | Some s1750 -> s1750) in
  let ev1750 = function
    | Turn.Text_start t1750 -> "Text_start " ^ t1750.id
    | Turn.Text_delta t1750 -> "Text_delta " ^ t1750.id ^ " " ^ t1750.text
    | Turn.Text_end t1750 -> "Text_end " ^ t1750.id
    | Turn.Reasoning_start t1750 -> "Reasoning_start " ^ t1750.id
    | Turn.Reasoning_delta t1750 ->
        "Reasoning_delta " ^ t1750.id ^ " " ^ t1750.text
    | Turn.Reasoning_end t1750 -> "Reasoning_end " ^ t1750.id
    | Turn.Tool_input_start t1750 -> "Tool_input_start " ^ t1750.id ^ " " ^ t1750.name
    | Turn.Tool_input_delta t1750 ->
        "Tool_input_delta " ^ t1750.id ^ " " ^ t1750.name ^ " " ^ t1750.text
    | Turn.Tool_input_end t1750 -> "Tool_input_end " ^ t1750.id ^ " " ^ t1750.name
    | Turn.Tool_input_error t1750 ->
        "Tool_input_error " ^ t1750.id ^ " " ^ t1750.name ^ " raw=" ^ t1750.raw
    | Turn.Tool_call t1750 ->
        "Tool_call " ^ t1750.id ^ " " ^ t1750.name ^ " " ^ js1750 t1750.input
        ^ " pe=" ^ (match t1750.providerExecuted with
                    | None -> "-" | Some x1750 -> b1750 x1750)
        ^ " nat=" ^ (match t1750.native with
                     | None -> "-" | Some ns1750 -> js1750 (obj1750 ns1750))
    | Turn.Finish t1750 ->
        "Finish " ^ Turn.finish_reason_to_string t1750.finish.Turn.reason
        ^ " raw=" ^ Option.value t1750.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1750 t1750.usage
    | Turn.Raw r1750 -> "Raw " ^ js1750 r1750
    | _ -> "Other" in
  let evs1750 = function
    | Ok es1750 ->
        "Ok[" ^ string_of_int (List.length es1750) ^ "] "
        ^ String.concat " | " (List.map ev1750 es1750)
    | Error e1750 -> "Error " ^ err1750 e1750 in
  let seq1750 ?(require1750 = true) ?(raw1750 = false) payloads1750 =
    let parser1750 =
      P1750.create_parser ~require_finish_reason:require1750
        ~include_raw:raw1750 () in
    let steps1750 =
      List.map (fun p1750 -> evs1750 (P1750.step parser1750 p1750)) payloads1750 in
    String.concat " ;; " steps1750
    ^ " ;; finish: " ^ evs1750 (P1750.finish_events parser1750) in
  let sse1750 ?(require1750 = true) ?(raw1750 = false) body1750 =
    evs1750
      (P1750.parse_sse ~require_finish_reason:require1750 ~include_raw:raw1750
         body1750) in
  let expl1750 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1750 ->
        "targets[" ^ String.concat "," t1750.targets ^ "]cap="
        ^ io1750 t1750.max_breakpoints in
  let asset1750 source1750 mt1750 : Ai_core.Media.asset =
    { source = source1750; media_type = mt1750 } in
  let bytes1750 mt1750 data1750 =
    asset1750 (Ai_core.Media.Bytes { data = data1750; media_type = mt1750 }) mt1750 in
  let b64_1750 mt1750 data1750 =
    asset1750 (Ai_core.Media.Base64 { data = data1750; media_type = mt1750 }) mt1750 in
  let url1750 mt1750 u1750 =
    asset1750
      (Ai_core.Media.Url { url = u1750; media_type = Some mt1750; expires_at = None })
      mt1750 in
  let ref1750 mt1750 =
    asset1750
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1750 })
      mt1750 in
  let try1750 f1750 = try js1750 (f1750 ()) with Failure m1750 -> "Failure:" ^ m1750 in
  let text1750 t1750 = Ai_core.Content_part.Text t1750 in
  let med1750 ?filename1750 a1750 =
    Ai_core.Content_part.Media { asset = a1750; filename = filename1750; native = None } in
  let marker1750 = Some (obj1750 [ ("type", str1750 "ephemeral") ]) in
  let asst1750 ?(text1750 = "") ?reasoning1750 ?(parts1750 = []) ?(calls1750 = []) () =
    P1750.Assistant
      { text = text1750; reasoning = reasoning1750; reasoning_parts = parts1750;
        tool_calls = calls1750 } in
  let call1750 id1750 name1750 input1750 : P1750.tool_call =
    { id = id1750; name = name1750; input = input1750; native = None } in
  let tool1750 name1750 =
    P1750.make_tool ~name:name1750 ~description:"d" ~input_schema:(obj1750 []) () in
  let body1750 r1750 = try1750 (fun () -> P1750.body r1750) in
  let schema1750 =
    obj1750
      [ ("type", str1750 "object");
        ("properties", obj1750 [ ("input", obj1750 [ ("type", str1750 "string") ]) ]);
        ("required", Message.Array [ str1750 "input" ]) ] in
  let ff1750 name1750 =
    P1750.make_tool ~name:name1750 ~description:"d" ~input_schema:schema1750
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1750 r1750 = expl1750 (P1750.explicit_of_request r1750) in
  let fr1750 r1750 =
    match P1750.map_finish_reason r1750 with
    | Ok f1750 -> Turn.finish_reason_to_string f1750
    | Error e1750 -> "Error:" ^ e1750.problem ^ ":" ^ e1750.message in
   let collected1750 = ref [] in
   let p1750 _label1750 value1750 = collected1750 := value1750 :: !collected1750 in
  (
  p1750 "consts rev" (P1750.adapter ^ "|" ^ P1750.path ^ "|" ^ P1750.default_base_url);
  p1750 "body empty model slash" (body1750 (req1750 ~model1750:"1750~Model?1750&z=3500" []));
  p1750 "js float 0" (js1750 (Message.Float (1750.875)));
  p1750 "js float 1" (js1750 (Message.Float (-1750.1750)));
  p1750 "js float 2" (js1750 (Message.Float (-17.50e12)));
  p1750 "js float 3" (js1750 (Message.Float (3.500e13)));
  p1750 "js float 4" (js1750 (Message.Float (3500.1750)));
  p1750 "js float 5" (js1750 (Message.Float (3e-323)));
  p1750 "js float 6" (js1750 (Message.Float (-17.50e-308)));
  p1750 "js float 7" (js1750 (Message.Float (1.7976931348623157e308)));
  p1750 "mj '00'" (js1750 (P1750.message_of_json (Json.Number "001750")));
  p1750 "mj '-00'" (js1750 (P1750.message_of_json (Json.Number "-1750.5")));
  p1750 "mj '+2'" (js1750 (P1750.message_of_json (Json.Number "1750e-3")));
  p1750 "mj '007'" (js1750 (P1750.message_of_json (Json.Number "1750__1750")));
  p1750 "mj '2.'" (js1750 (P1750.message_of_json (Json.Number ".1750e2")));
  p1750 "mj '.25'" (js1750 (P1750.message_of_json (Json.Number "+.1750")));
  p1750 "mj '2e'" (js1750 (P1750.message_of_json (Json.Number "1750E")));
  p1750 "mj '2e-'" (js1750 (P1750.message_of_json (Json.Number "1750E-")));
  p1750 "mj '0x1f'" (js1750 (P1750.message_of_json (Json.Number "0o17")));
  p1750 "mj '2_000'" (js1750 (P1750.message_of_json (Json.Number "_1750")));
  p1750 "jom 0.2" (Json.to_string (P1750.json_of_message (Message.Float (-0.))));
  p1750 "jom 2e6" (Json.to_string (P1750.json_of_message (Message.Float (17.50e6))));
  p1750 "jom 2e7" (Json.to_string (P1750.json_of_message (Message.Float (-17.50e7))));
  p1750 "jom -2e-7" (Json.to_string (P1750.json_of_message (Message.Float (3.141592653589793))));
  p1750 "jom 5.49175013500175023" (Json.to_string (P1750.json_of_message (Message.Float (-. nan))));
  p1750 "jom nan" (Json.to_string (P1750.json_of_message (Message.Float (infinity))));
  p1750 "jom infinity" (Json.to_string (P1750.json_of_message (Message.Float (17501750.1750))));
  p1750 "jom neg_infinity" (Json.to_string (P1750.json_of_message (Message.Float (175017501750175017501750.))));
  p1750 "field shape" (js1750 (obj1750 (P1750.opt_field "zz1750" (Some (Message.Array [])) [("yy1750", Message.Bool true)])));
  p1750 "field shape" (io1750 (P1750.int_field "mm1750" (obj1750 [("mm1750", str1750 "1750")])));
  p1750 "native header" ((match P1750.native_header (Some [("a", obj1750 [("header", Message.Bool true)])]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "native header" ((match P1750.native_header (Some [("a", Message.Int 1750)]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "native header" ((match P1750.native_header (Some [("a", obj1750 [("header", Message.Float 17.50)]); ("b", obj1750 [("header", Message.Array [str1750 "h1750"])])]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "native header" ((match P1750.native_header (Some [("a", obj1750 [("HEADER", str1750 "cap1750")])]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "native header" ((match P1750.native_header (Some [("a", obj1750 [("header", obj1750 [("y1750", Message.Int 3500)])])]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "native header" ((match P1750.native_header (Some [("k1750", obj1750 [("header", obj1750 [("header", str1750 "3500")])])]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "native header" ((match P1750.native_header (Some [("a", obj1750 [("header", str1750 "first1750"); ("header", str1750 "second1750")])]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "native header" ((match P1750.native_header (Some [("header", str1750 "bare1750")]) with None -> "None" | Some j1750 -> Json.to_string j1750));
  p1750 "audio audio/aac1750" (P1750.audio_format "audio/wav1750");
  p1750 "audio audio/x-aac1750" (P1750.audio_format "audio/x-wav1750");
  p1750 "audio audio/xx-aac1750" (P1750.audio_format "audio/vnd.wav1750");
  p1750 "audio audio/X-AAC1750" (P1750.audio_format "Audio/Wav1750");
  p1750 "audio aac" (P1750.audio_format "wav");
  p1750 "audio x-flac" (P1750.audio_format "x-wav");
  p1750 "audio audio/vnd.wave;codecs=1750" (P1750.audio_format "audio/webm;codecs=1750");
  p1750 "audio audio/" (P1750.audio_format "audio/1750");
  p1750 "audio /" (P1750.audio_format "/1750");
  p1750 "audio " (P1750.audio_format "");
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (bytes1750 "image/avif1750" "zz1750") None));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (b64_1750 "image/tiff1750" "SUkq") (Some "x1750.tiff")));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (url1750 "video/mkv1750" "http://v1750") None));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (bytes1750 "video/avi1750" "zz1750") None));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (ref1750 "audio/wav1750") None));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (ref1750 "image/png1750") (Some "n1750.png")));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (bytes1750 "text/md1750" "#1750") None));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (url1750 "audio/wav" "http://j1750") None));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (bytes1750 "audio/flac1750" "zz1750") (Some "a1750.flac")));
  p1750 "media" (try1750 (fun () -> P1750.lower_media_part (b64_1750 "audio/aac1750" "RklG") None));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content None [text1750 "c1750"; text1750 "d1750"; text1750 "e1750"]));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content marker1750 [med1750 (bytes1750 "image/png" "zz"); text1750 "m1750"]));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content None [med1750 (url1750 "image/jpeg" "http://j"); med1750 (url1750 "image/png" "http://i")]));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content marker1750 [med1750 (url1750 "image/gif" "http://g")]));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content None [text1750 " "]));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content None [med1750 (url1750 "image/png" "http://i"); med1750 (url1750 "image/gif" "http://g"); text1750 "after1750"]));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content marker1750 [text1750 "y1750"; text1750 "z1750"]));
  p1750 "luc" (try1750 (fun () -> P1750.lower_user_content (Some (obj1750 [("type", str1750 "ephemeral"); ("ttl", Message.Int 1750)])) [text1750 "b1750"]));
  p1750 "wrap lower" (P1750.wrap_system_update "&amp;1750;");
  p1750 "wrap lower" (P1750.wrap_system_update "'1750' & \"x\"");
  p1750 "wrap lower" (P1750.wrap_system_update "&lt;1750&gt;");
  p1750 "wrap lower" (try1750 (fun () -> P1750.lower_message (P1750.System "\n1750")));
  p1750 "wrap lower" (try1750 (fun () -> P1750.lower_message (P1750.User "  u1750  ")));
  p1750 "wrap lower" (try1750 (fun () -> P1750.lower_message (P1750.System_update "\t")));
  p1750 "wrap lower" (try1750 (fun () -> P1750.lower_message ~groq:true (P1750.System_update "")));
  p1750 "wrap lower" (try1750 (fun () -> P1750.lower_message (P1750.User_content [text1750 ""])));
  p1750 "wrap lower" (try1750 (fun () -> P1750.lower_message (P1750.User_content [text1750 "h1750"])));
  p1750 "wrap lower" (try1750 (fun () -> P1750.lower_message ~custom:(P1750.custom_tools [ff1750 "g1750"] ["text"]) (P1750.User "u1750")));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message (asst1750 ~reasoning1750:"r1750" ~text1750:"" ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message (asst1750 ~text1750:"" ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message ~groq:true (asst1750 ~text1750:"t1750" ~reasoning1750:"r1750" ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message (asst1750 ~calls1750:[call1750 "1750" "f1750" (Message.Array [])] ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message (asst1750 ~text1750:"t" ~calls1750:[call1750 "1" "f" (str1750 "raw1750")] ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message (asst1750 ~calls1750:[call1750 "1" "f" (Message.Bool true); call1750 "22" "g" (Message.Float (-17.50))] ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message ~custom:(P1750.custom_tools [ff1750 "f1750"] ["text"]) (asst1750 ~calls1750:[call1750 "1" "f" (obj1750 [("input", str1750 "")])] ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message ~custom:(P1750.custom_tools [ff1750 "f1750"] ["text"]) (asst1750 ~calls1750:[call1750 "1" "f" (obj1750 [("input", Message.Int 1750)])] ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message ~custom:(P1750.custom_tools [ff1750 "f1750"] ["text"]) (asst1750 ~calls1750:[call1750 "1" "g" (obj1750 [("input", Message.Array [])])] ())));
  p1750 "assistant" (try1750 (fun () -> P1750.lower_message (asst1750 ~parts1750:[("q1750", Some [("openai", obj1750 [("k1750", str1750 "v1750")])]); ("p1750", None)] ~text1750:"t1750" ())));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Tool_result {id="y1750"; content="s1750"})));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Tool_result {id=""; content=""})));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Tool_result_content {id="1"; content=[text1750 "cap1750 head"; med1750 (url1750 "image/png" "http://i")]})));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Tool_result_content {id="1"; content=[text1750 "only1750"; text1750 "more1750"]})));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Assistant_content [text1750 ""])));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Assistant_content [med1750 (url1750 "image/png" "http://i"); text1750 "a1750"])));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Assistant_compaction {provider="r1750"; id=Some "i1750"; encrypted=None; text=Some "t1750"})));
  p1750 "toolcontent" (try1750 (fun () -> P1750.lower_message (P1750.Effort_update (Some "high1750"))));
  p1750 "cached" (try1750 (fun () -> P1750.lower_message_cached None (P1750.System "s1750")));
  p1750 "cached" (try1750 (fun () -> P1750.lower_message_cached marker1750 (P1750.User_content [text1750 "c1750"])));
  p1750 "cached" (try1750 (fun () -> P1750.lower_message_cached None (P1750.User "u1750")));
  p1750 "cached" (try1750 (fun () -> P1750.lower_message_cached marker1750 (P1750.User_content [text1750 "b1750"; text1750 "a1750"])));
  p1750 "cached" (try1750 (fun () -> P1750.lower_message_cached None (asst1750 ~text1750:"t1750" ~reasoning1750:"r1750" ())));
  p1750 "cached" (try1750 (fun () -> P1750.lower_message_cached None (P1750.Tool_result {id="1"; content="r1750"})));
  p1750 "cached" (js1750 (Message.Array (P1750.lower_messages_cached None (P1750.User "u1750"))));
  p1750 "cached" (js1750 (Message.Array (P1750.lower_messages_cached marker1750 (P1750.Tool_result_content {id="1"; content=[text1750 "a1750"; text1750 "b1750"]}))));
  p1750 "cached" (js1750 (Message.Array (P1750.lower_messages_cached marker1750 (P1750.User_content [med1750 (url1750 "image/png" "http://i")]))));
  p1750 "cached" (try1750 (fun () -> P1750.lower_message_cached None (P1750.System_update "x1750")));
  p1750 "has tool" (b1750 (P1750.has_tool_history [P1750.User "u1750"; P1750.Tool_result {id="1"; content="r1750"}]));
  p1750 "has tool" (b1750 (P1750.has_tool_history [asst1750 ~text1750:"t1750" ()]));
  p1750 "has tool" (b1750 (P1750.has_tool_history [P1750.System "s1750"]));
  p1750 "has tool" (b1750 (P1750.has_tool_history [P1750.Assistant_content [text1750 "a1750"]]));
  p1750 "has tool" (b1750 (P1750.has_tool_history [asst1750 ~reasoning1750:"r1750" ()]));
  p1750 "has tool" (b1750 (P1750.has_tool_history [P1750.Tool_result_content {id="1"; content=[text1750 "r1750"]}; P1750.User "u1750"]));
  p1750 "contains" (b1750 (P1750.contains_sub "17505" "05"));
  p1750 "contains" (b1750 (P1750.contains_sub "abc1750" "c5"));
  p1750 "contains" (b1750 (P1750.contains_sub "1750" ""));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"groq-1750" ~base_url1750:"" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"groq1750" ~base_url1750:"" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"groq1750" ~base_url1750:"" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"openrouter-1750" ~base_url1750:"" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"openrouter1750" ~base_url1750:"" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"openrouter1750" ~base_url1750:"" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"together-1750" ~base_url1750:"" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"together1750" ~base_url1750:"" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"together1750" ~base_url1750:"" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"fireworks-1750" ~base_url1750:"" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"fireworks1750" ~base_url1750:"" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"fireworks1750" ~base_url1750:"" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"cerebras-1750" ~base_url1750:"" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"cerebras1750" ~base_url1750:"" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"cerebras1750" ~base_url1750:"" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"xai-1750" ~base_url1750:"" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"xai1750" ~base_url1750:"" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"xai1750" ~base_url1750:"" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"perplexity-1750" ~base_url1750:"" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"perplexity1750" ~base_url1750:"" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"perplexity1750" ~base_url1750:"" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"x" ~base_url1750:"https://api.deepseek.com/v1" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"x" ~base_url1750:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"x" ~base_url1750:"https://api.deepseek.com/v1" [])));
  p1750 "detect" (P1750.max_tokens_field (req1750 ~provider1750:"x" ~base_url1750:"https://api.moonshot.ai/v1" []) ^ "/" ^ b1750 (P1750.supports_store (req1750 ~provider1750:"x" ~base_url1750:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1750 (P1750.supports_strict_mode (req1750 ~provider1750:"x" ~base_url1750:"https://api.z.ai/api/paas/v4" [])));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"openai" ~base_url1750:"" ~model1750:"gpt-1750-mini" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"digitalocean" ~base_url1750:"" ~model1750:"claude-1750" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"openrouter" ~base_url1750:"" ~model1750:"anthropic/claude-1750-sonnet" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"openrouter" ~base_url1750:"" ~model1750:"openai/gpt-1750" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"alibaba" ~base_url1750:"" ~model1750:"qwen3-1750" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"alibaba" ~base_url1750:"" ~model1750:"qwq-1750-max" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"alibaba" ~base_url1750:"" ~model1750:"glm-1750-air" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"x" ~base_url1750:"https://openrouter.ai/api/v1" ~model1750:"google/gemini-1750-pro" []));
  p1750 "explicit" (show_expl1750 (req1750 ~provider1750:"x" ~base_url1750:"https://inference.do-ai.run/v1" ~model1750:"m1750" []));
  p1750 "split" ((let (s1750,o1750,r1750)=P1750.split_system [P1750.System "a1750"; P1750.System "b1750"] in String.concat "+" s1750 ^ "@" ^ string_of_int o1750 ^ "/" ^ string_of_int (List.length r1750)));
  p1750 "split" ((let (s1750,o1750,r1750)=P1750.split_system [P1750.User "u"; P1750.System "a1750"; P1750.System_update "x1750"] in String.concat "+" s1750 ^ "@" ^ string_of_int o1750 ^ "/" ^ string_of_int (List.length r1750)));
  p1750 "split" ((let (s1750,o1750,r1750)=P1750.split_system [P1750.System_update "x1750"; P1750.User "u"] in String.concat "+" s1750 ^ "@" ^ string_of_int o1750 ^ "/" ^ string_of_int (List.length r1750)));
  p1750 "split" ((let (s1750,o1750,r1750)=P1750.split_system [P1750.System "d1750"; P1750.User "u"; P1750.System ""] in String.concat "+" s1750 ^ "@" ^ string_of_int o1750 ^ "/" ^ string_of_int (List.length r1750)));
  p1750 "abstract" ((let a1750=P1750.abstract_message (P1750.System_update "s1750") in a1750.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1750 -> pt1750.Ai_core.Cache_policy.kind) a1750.content)));
  p1750 "abstract" ((let a1750=P1750.abstract_message (P1750.User_content [text1750 "u1750"]) in a1750.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1750 -> pt1750.Ai_core.Cache_policy.kind) a1750.content)));
  p1750 "abstract" ((let a1750=P1750.abstract_message (P1750.Tool_result_content {id="1"; content=[text1750 "r1750"]}) in a1750.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1750 -> pt1750.Ai_core.Cache_policy.kind) a1750.content)));
  p1750 "abstract" ((let a1750=P1750.abstract_message (asst1750 ~text1750:"a1750" ()) in a1750.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1750 -> pt1750.Ai_core.Cache_policy.kind) a1750.content)));
  p1750 "abstract" ((let a1750=P1750.abstract_message (P1750.Effort_update (Some "low1750")) in a1750.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1750 -> pt1750.Ai_core.Cache_policy.kind) a1750.content)));
  p1750 "cache" ((let (mm1750,tm1750)=P1750.cache_markers (req1750 [P1750.System "s1750"; P1750.User "u1750"]) in string_of_int (List.length mm1750) ^ "/" ^ string_of_int (List.length tm1750)));
  p1750 "cache" ((let (mm1750,tm1750)=P1750.cache_markers { (req1750 ~provider1750:"openrouter" [P1750.User "u"; P1750.System "s"]) with P1750.tools=[tool1750 "f1750"; tool1750 "g1750"] } in String.concat "," (List.map (fun (i1750,m1750)->string_of_int i1750 ^ "=" ^ (match m1750 with None->"-"|Some v1750->js1750 v1750)) mm1750) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1750->js1750 v1750) tm1750)));
  p1750 "cache" ((let p1750=P1750.cache_placement { (req1750 ~provider1750:"digitalocean" [P1750.User "u"]) with P1750.tools=[tool1750 "f1750"] } in string_of_int (List.length p1750.system_hints) ^ "/" ^ string_of_int (List.length p1750.message_hints) ^ "/" ^ string_of_int (List.length p1750.tool_hints)));
  p1750 "cache" (body1750 { (req1750 ~provider1750:"openrouter" [P1750.User "u"]) with P1750.tools=[tool1750 "f1750"; tool1750 "g1750"] });
  p1750 "cache" (body1750 { (req1750 [P1750.System "s"; P1750.User "u"]) with P1750.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some false });
  p1750 "cache" (body1750 { (req1750 [P1750.System "s"; P1750.User "u"]) with P1750.cache=None; cache_marker_writer=Some true });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.max_tokens=Some 0 });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.temperature=Some 3.500 });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.top_p=Some 3.500; frequency_penalty=Some (-1.750); presence_penalty=Some 1.750 });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.seed=Some (-1750); stop=Some ["b1750"; "c1750"] });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.reasoning_effort=Some "high1750" });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.store=Some false });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.parallel_tool_calls=Some true });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.metadata=Some []; safety_identifier=None; prompt_cache_key=None; service_tier=Some "flex1750"; verbosity=Some "high1750" });
  p1750 "body opts" (body1750 { (req1750 [P1750.User "u"]) with P1750.stream_usage=false });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[] });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[tool1750 "g1750"; tool1750 "f1750"]; tool_choice=Some P1750.Required });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[tool1750 "g1750"]; tool_choice=Some P1750.Auto });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[tool1750 "f1750"; tool1750 "g1750"]; tool_choice=Some P1750.None_choice });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[tool1750 "f1750"]; tool_choice=Some (P1750.Function "f1750") });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tool_choice=Some P1750.Required });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tool_choice=Some (P1750.Function "z1750") });
  p1750 "body tools" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[P1750.make_tool ~name:"n1750" ~description:"d1750" ~input_schema:(obj1750 []) ()] });
  p1750 "body tools" (body1750 { (req1750 ~provider1750:"groq" [P1750.User "u"]) with P1750.groq=false; tools=[tool1750 "f1750"] });
  p1750 "body msgs" (body1750 (req1750 [P1750.User "u1750"; asst1750 ~text1750:"a1750" (); P1750.System "s1750"]));
  p1750 "body msgs" (body1750 (req1750 [P1750.System_update "x1750"; P1750.User "u"]));
  p1750 "body msgs" (body1750 (req1750 [P1750.System_update "x1750"; P1750.System "s1750"; P1750.User "u"]));
  p1750 "body msgs" (body1750 (req1750 [P1750.System "s1750"; P1750.System ""; P1750.User "u"]));
  p1750 "body msgs" (body1750 { (req1750 [P1750.User "u"]) with P1750.groq=true; reasoning_format=Some "parsed1750"; include_reasoning=Some true; user=None });
  p1750 "body msgs" (body1750 { (req1750 ~model1750:"gpt-oss-1750" [P1750.User "u"]) with P1750.groq=true });
  p1750 "body msgs" (body1750 { (req1750 [asst1750 ~reasoning1750:"r1750" ()]) with P1750.groq=true });
  p1750 "body msgs" (body1750 (req1750 [P1750.User "u1750"; P1750.Tool_result {id="1"; content="r1750"}]));
  p1750 "classify" (err1750 (P1750.classify ~message:"" ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"m1750" ~status:0 ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"rate_limit1750" ~status:429 ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"quota1750" ~status:403 ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"m" ~status:1750 ~code:"invalid_api_key1750" ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"m" ~status:1750 ~code:"model_not_found1750" ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"m" ~status:1750 ~retry_after_ms:0 ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"m" ~status:1750 ~headers:[("Retry-After","1750")] ~url:"https://api.openai.com/v1750" ()));
  p1750 "classify" (err1750 (P1750.classify ~message:"context_length1750" ~status:400 ()));
  p1750 "http ci" (err1750 (P1750.with_http (P1750.classify ~message:"m1750" ()) ~url:"https://c1750/x" ~status:0 ~headers:[]));
  p1750 "http ci" (err1750 (P1750.with_http (P1750.classify ~message:"m1750b" ~status:1750 ()) ~url:"https://d1750" ~status:1750 ~headers:[("Z1750","w")]));
  p1750 "http ci" (b1750 (P1750.contains_ci "World1750" "WOR"));
  p1750 "http ci" (b1750 (P1750.contains_ci "World1750" "1750x"));
  p1750 "http ci" (b1750 (P1750.contains_ci "a" "A"));
  p1750 "http ci" (b1750 (P1750.contains_ci "" ""));
  p1750 "finish stop" (fr1750 "Stop");
  p1750 "finish length" (fr1750 "LENGTH");
  p1750 "finish tool_calls" (fr1750 "tool_calls1750");
  p1750 "finish content_filter" (fr1750 "content_filter1750");
  p1750 "finish function_call" (fr1750 "function_call1750");
  p1750 "finish eos" (fr1750 "eos");
  p1750 "finish end_turn" (fr1750 "end_turn1750");
  p1750 "finish max_tokens" (fr1750 "max_tokens1750");
  p1750 "finish refusal" (fr1750 "refusal1750");
  p1750 "usage" (fo1750 (P1750.sum_tokens [Some 17.50; Some 1750.]));
  p1750 "usage" (fo1750 (P1750.sum_tokens [Some 1750.; Some (-1750.)]));
  p1750 "usage" (usage1750 (P1750.map_usage (Some (obj1750 [("prompt_tokens",Message.Int 0)]))));
  p1750 "usage" (usage1750 (P1750.map_usage None));
  p1750 "usage" (usage1750 (P1750.map_usage (Some (obj1750 [("prompt_tokens",Message.Int 3500);("completion_tokens",Message.Int 1750);("total_tokens",Message.Int 1750)]))));
  p1750 "usage" (usage1750 (P1750.map_usage (Some (obj1750 [("prompt_tokens",Message.Int 1750);("prompt_tokens_details",obj1750 [("cached_tokens",Message.Int 3500)])]))));
  p1750 "usage" (usage1750 (P1750.map_usage (Some (obj1750 [("completion_tokens",Message.Int 1750);("completion_tokens_details",obj1750 [("reasoning_tokens",Message.Int 0)])]))));
  p1750 "usage" (usage1750 (P1750.map_usage (Some (obj1750 [("prompt_tokens",str1750 "1750");("completion_tokens",Message.Float 1750.9)]))));
  p1750 "usage" (usage1750 (P1750.map_usage (Some (obj1750 [("cost",Message.Float (-1.750))]))));
  p1750 "reasoning" ((match P1750.reasoning_delta (obj1750 [("reasoning_content",str1750 "")]) with None->"None"|Some (k1750,t1750)->k1750^"="^t1750));
  p1750 "reasoning" ((match P1750.reasoning_delta (obj1750 [("reasoning_text",str1750 "r1750")]) with None->"None"|Some (k1750,t1750)->k1750^"="^t1750));
  p1750 "reasoning" ((match P1750.reasoning_delta (obj1750 [("reasoning",str1750 "r1750");("reasoning_text",str1750 "r1750b")]) with None->"None"|Some (k1750,t1750)->k1750^"="^t1750));
  p1750 "reasoning" ((match P1750.reasoning_delta (obj1750 [("reasoning",Message.Int 1750)]) with None->"None"|Some (k1750,t1750)->k1750^"="^t1750));
  p1750 "reasoning" (so1750 (P1750.reasoning_detail_text (obj1750 [("reasoning_details",Message.Array [obj1750 [("type",str1750 "reasoning.summary");("summary",str1750 "S1750")]])]) ~hide_summary:false));
  p1750 "reasoning" (so1750 (P1750.reasoning_detail_text (obj1750 [("reasoning_details",Message.Array [obj1750 [("type",str1750 "reasoning.text");("text",str1750 "T1750")]])]) ~hide_summary:true));
  p1750 "reasoning" (so1750 (P1750.reasoning_detail_text (obj1750 [("reasoning_details",Message.Array [])]) ~hide_summary:false));
  p1750 "reasoning" (so1750 (P1750.reasoning_detail_text (obj1750 [("reasoning_details",Message.Array [obj1750 [("type",str1750 "reasoning.encrypted1750")]])]) ~hide_summary:false));
  p1750 "step" (seq1750 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1750\",\"function\":{\"name\":\"f1750\",\"arguments\":\"{\\\"x\\\":1750}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1750 "step" (seq1750 ["{\"choices\":[{\"delta\":{\"content\":\"\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1750 "step" (seq1750 ["{\"choices\":[{\"delta\":{\"refusal\":\"\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1750 "step" (seq1750 ["{\"error\":{\"message\":\"boom1750\",\"code\":1750}}"]);
  p1750 "step" (seq1750 ["1750garbage"; "{\"choices\":[{\"delta\":{\"content\":\"a1750\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1750 "step" (seq1750 ["{\"choices\":[{\"delta\":{\"content\":true},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1750 "step" (seq1750 ["{\"choices\":[]}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1750 "step" (seq1750 ["{\"choices\":[{\"delta\":\"x1750\",\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1750 "step" (seq1750 ["{\"choices\":[{\"delta\":{\"reasoning_content\":\"r1750\",\"content\":\"a1750\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1750 "step usage" (seq1750 ["{\"usage\":{\"completion_tokens\":1750,\"completion_tokens_details\":{\"reasoning_tokens\":1750}}}"; "[DONE]"]);
  p1750 "step usage" (seq1750 ["{\"choices\":[{\"delta\":{\"content\":\"a1750\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":1750}}"; "[DONE]"]);
  p1750 "step usage" (seq1750 ~raw1750:false ["{\"choices\":[{\"delta\":{\"content\":\"a1750\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1750 "step usage" (seq1750 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1750\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1750 "step usage" (seq1750 ["{\"choices\":[{\"delta\":{\"content\":\"x1750\"},\"finish_reason\":\"stop1750\"}]}"; "[DONE]"]);
  p1750 "step usage" (seq1750 ["{\"choices\":[{\"delta\":{\"content\":\"a1750\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":1.750}}"; "[DONE]"]);
  p1750 "step tools" (seq1750 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":2,\"id\":\"d1750\",\"function\":{\"name\":\"g1750\",\"arguments\":\"{\\\"y\\\":1750}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1750 "step tools" (seq1750 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1750\",\"function\":{\"name\":\"f1750\",\"arguments\":\"[1750\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1750\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1750 "step tools" (seq1750 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1750\",\"function\":{\"name\":\"f1750\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1750\",\"function\":{\"name\":\"f1750\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1750 "step tools" (seq1750 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1750\",\"function\":{\"name\":\"\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1750 "step tools" (seq1750 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":\"f1750\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1750 "step tools" (seq1750 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1750\",\"function\":{\"name\":\"f1750\",\"arguments\":\"[1750\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1750 "sse" (sse1750 "id:1750\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1750\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1750 "sse" (sse1750 "retry:1750\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1750\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1750 "sse" (sse1750 "data:[DONE]\n\n");
  p1750 "sse" (sse1750 "\n\n");
  p1750 "sse" (sse1750 ~require1750:true "data: {\"choices\":[{\"delta\":{\"content\":\"a1750\"},\"finish_reason\":\"length\"}]}\n\n");
  p1750 "sse" (sse1750 "event:error1750\ndata: {\"error\":{\"message\":\"boom1750\"}}\n\n");
  p1750 "sse" (sse1750 "data: {\"choices\":[{\"delta\":{\"content\":\"a1750\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n");
  p1750 "sse" (sse1750 "data: {\"choices\":[{\"delta\":{\"content\":\"a1750\"}}]}\r\n\r\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1750 "custom" (String.concat "," (List.map fst (P1750.custom_tools [ff1750 "f1750"] ["grammar1750"; "text"])));
  p1750 "custom" (String.concat "," (List.map fst (P1750.custom_tools [ff1750 "g1750"] ["text"; "grammar1750"])));
  p1750 "custom" (String.concat "," (List.map fst (P1750.custom_tools [] ["text"])));
  p1750 "custom" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[ff1750 "f1750"]; freeform_formats=["text"; "grammar1750"] });
  p1750 "custom" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[ff1750 "f1750"; tool1750 "g1750"]; freeform_formats=["grammar1750"] });
  p1750 "custom" (body1750 { (req1750 [P1750.User "u"; asst1750 ~calls1750:[call1750 "c1" "f1750" (obj1750 [("input",str1750 "bye1750")])] ()]) with P1750.tools=[ff1750 "f1750"]; freeform_formats=["text"] });
  p1750 "tail" (body1750 (req1750 ~provider1750:"openrouter" ~base_url1750:"https://example.org" ~model1750:"m1750" [P1750.User "u"]));
  p1750 "tail" (js1750 (Message.Array [Message.Object [("a1750", Message.Int 3500)]; str1750 "y1750"]));
  p1750 "tail" (seq1750 ["{\"choices\":[{\"delta\":{\"content\":\"a1750\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late3500\"}}"]);
  p1750 "tail" (usage1750 (P1750.map_usage (Some (obj1750 [("cost",Message.Float 17.50);("completion_tokens",Message.Int 1750)]))));
  p1750 "tail" (fr1750 "stop1750");
  p1750 "tail" (P1750.audio_format "audio/ogg;codecs=opus");
  p1750 "tail" (try1750 (fun () -> P1750.lower_message (P1750.User_content [text1750 "cap1750"; med1750 (url1750 "image/png" "http://i")])));
  p1750 "tail" (body1750 { (req1750 [P1750.User "u"]) with P1750.tools=[tool1750 "f1750"]; parallel_tool_calls=Some true; tool_choice=Some P1750.Auto })
   );
   let all1750 = List.rev !collected1750 in
   let slice1750 a1750 b1750 =
     List.filteri (fun i1750 _ -> i1750 >= a1750 && i1750 < b1750) all1750
   in
   check "D1750 1 consts rev"
     (slice1750 0 8 =
      [
        "openai-chat|/chat/completions|https://api.openai.com/v1";
        "{\"model\":\"1750~Model?1750&z=3500\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1750.88";
        "-1750.17";
        "-17500000000000.0";
        "35000000000000.0";
        "3500.18";
        "2.96439e-323" ])
   ;
   check "D1750 2 js float 6"
     (slice1750 8 16 =
      [
        "-1.75e-307";
        "179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123348274797826204144723168738177180919299881250404026184124858368.0";
        "1750";
        "-1750.5";
        "1.75";
        "17501750";
        "17.5";
        "0.175" ])
   ;
   check "D1750 3 mj '2e'"
     (slice1750 16 24 =
      [
        "0.0";
        "0.0";
        "15";
        "1750.0";
        "-0";
        "1.75e+07";
        "-1.75e+08";
        "3.14159" ])
   ;
   check "D1750 4 jom 5.49175013500175023"
     (slice1750 24 32 =
      [
        "-nan";
        "inf";
        "1.75018e+07";
        "1.75018e+23";
        "{\"yy1750\":true,\"zz1750\":[]}";
        "None";
        "None";
        "None" ])
   ;
   check "D1750 5 native header"
     (slice1750 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "\"first1750\"";
        "None";
        "wav1750";
        "wav1750" ])
   ;
   check "D1750 6 audio audio/xx-aac1750"
     (slice1750 40 48 =
      [
        "vnd.wav1750";
        "Wav1750";
        "wav";
        "wav";
        "webm;codecs=1750";
        "1750";
        "1750";
        "" ])
   ;
   check "D1750 7 media"
     (slice1750 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/avif1750;base64,enoxNzUw\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/tiff1750;base64,SUkq\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1750\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/avi1750;base64,enoxNzUw\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/md1750";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1750 8 media"
     (slice1750 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxNzUw\",\"format\":\"flac1750\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"RklG\",\"format\":\"aac1750\"}}";
        "\"c1750d1750e1750\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}},{\"type\":\"text\",\"text\":\"m1750\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}}]";
        "\" \"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://g\"}},{\"type\":\"text\",\"text\":\"after1750\"}]" ])
   ;
   check "D1750 9 luc"
     (slice1750 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"y1750\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"z1750\"}]";
        "[{\"type\":\"text\",\"text\":\"b1750\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":1750}}]";
        "<system-update>\010&amp;amp;1750;\010</system-update>";
        "<system-update>\010'1750' &amp; \"x\"\010</system-update>";
        "<system-update>\010&amp;lt;1750&amp;gt;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\n1750\"}";
        "{\"role\":\"user\",\"content\":\"  u1750  \"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\t\\n</system-update>\"}" ])
   ;
   check "D1750 10 wrap lower"
     (slice1750 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\n\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1750\"}";
        "{\"role\":\"user\",\"content\":\"u1750\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"r1750\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"t1750\",\"reasoning\":\"r1750\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1750\",\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"arguments\":\"[]\"}}]}" ])
   ;
   check "D1750 11 assistant"
     (slice1750 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"\\\"raw1750\\\"\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"true\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"-17.5\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":1750}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":[]}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1750\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"y1750\",\"content\":\"s1750\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"\",\"content\":\"\"}" ])
   ;
   check "D1750 12 toolcontent"
     (slice1750 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1750 head\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1750\\nmore1750\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":\"s1750\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"c1750\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1750 13 cached"
     (slice1750 96 104 =
      [
        "{\"role\":\"user\",\"content\":\"u1750\"}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"b1750\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"a1750\"}]}";
        "{\"role\":\"assistant\",\"content\":\"t1750\",\"reasoning_content\":\"r1750\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1750\"}";
        "[{\"role\":\"user\",\"content\":\"u1750\"}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"a1750\\nb1750\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1750\\n</system-update>\"}" ])
   ;
   check "D1750 14 has tool"
     (slice1750 104 112 =
      [
        "true";
        "false";
        "false";
        "false";
        "false";
        "true";
        "true";
        "false" ])
   ;
   check "D1750 15 contains"
     (slice1750 112 120 =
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
   check "D1750 16 detect"
     (slice1750 120 128 =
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
   check "D1750 17 explicit"
     (slice1750 128 136 =
      [
        "none";
        "none";
        "all";
        "a1750+b1750@2/0";
        "@0/3";
        "@0/2";
        "d1750@1/2";
        "user:text" ])
   ;
   check "D1750 18 abstract"
     (slice1750 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-,-";
        "0/1/1";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1750 19 cache"
     (slice1750 144 152 =
      [
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":0,\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":3.5,\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":3.5,\"frequency_penalty\":-1.75,\"presence_penalty\":1.75,\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":-1750,\"stop\":[\"b1750\",\"c1750\"],\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"high1750\",\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1750 20 body opts"
     (slice1750 152 160 =
      [
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"verbosity\":\"high1750\",\"service_tier\":\"flex1750\",\"metadata\":{}}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":{\"type\":\"function\",\"function\":{\"name\":\"f1750\"}},\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1750 21 body tools"
     (slice1750 160 168 =
      [
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"z1750\", which is not one of the request's tools";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"n1750\",\"description\":\"d1750\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u1750\"},{\"role\":\"assistant\",\"content\":\"a1750\"},{\"role\":\"system\",\"content\":\"s1750\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1750\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"<system-update>\\nx1750\\n</system-update>\"},{\"role\":\"system\",\"content\":\"s1750\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"system\",\"content\":\"s1750\"},{\"role\":\"system\",\"content\":\"\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1750 22 body msgs"
     (slice1750 168 176 =
      [
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed1750\",\"include_reasoning\":true}";
        "{\"model\":\"gpt-oss-1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1750\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u1750\"},{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1750\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg= status=None code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1750 status=Some 0 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=rate_limit1750 status=Some 429 code=None body=None http=None retry=None cause=None";
        "problem=auth msg=quota1750 status=Some 403 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1750 23 classify"
     (slice1750 176 184 =
      [
        "problem=internal msg=m status=Some 1750 code=Some invalid_api_key1750 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1750 code=Some model_not_found1750 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1750 code=None body=None http=None retry=Some 0 cause=None";
        "problem=internal msg=m status=Some 1750 code=None body=None http=https://api.openai.com/v1750/1750/retry-after=1750 retry=None cause=None";
        "problem=invalid-request msg=context_length1750 status=Some 400 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1750 status=Some 0 code=None body=None http=https://c1750/x/0/ retry=None cause=None";
        "problem=internal msg=m1750b status=Some 1750 code=None body=None http=https://d1750/1750/z1750=w retry=None cause=None";
        "true" ])
   ;
   check "D1750 24 http ci"
     (slice1750 184 192 =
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
   check "D1750 25 finish eos"
     (slice1750 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1767.5";
        "Some 0.";
        "in=Some 0. out=None nonc=Some 0. cr=None cw=None rs=None tot=Some 0. cost=None src=-";
        "None" ])
   ;
   check "D1750 26 usage"
     (slice1750 200 208 =
      [
        "in=Some 3500. out=Some 1750. nonc=Some 3500. cr=None cw=None rs=None tot=Some 1750. cost=None src=-";
        "in=Some 1750. out=None nonc=Some 0. cr=Some 3500. cw=None rs=None tot=Some 1750. cost=None src=-";
        "in=None out=Some 1750. nonc=None cr=None cw=None rs=Some 0. tot=Some 1750. cost=None src=-";
        "in=None out=Some 1750.9 nonc=None cr=None cw=None rs=None tot=Some 1750.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-";
        "None";
        "reasoning_text=r1750";
        "reasoning=r1750" ])
   ;
   check "D1750 27 reasoning"
     (slice1750 208 216 =
      [
        "None";
        "Some S1750";
        "Some T1750";
        "None";
        "None";
        "Ok[2] Tool_input_start c1750 f1750 | Tool_input_delta c1750 f1750 {\"x\":1750} ;; Ok[3] Tool_input_end c1750 f1750 | Tool_call c1750 f1750 {\"x\":1750} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1750 28 step"
     (slice1750 216 224 =
      [
        "Error problem=internal msg=boom1750 status=Some 1750 code=None body=Some {\"error\":{\"message\":\"boom1750\",\"code\":1750}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1750 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1750 | Text_start text-0 | Text_delta text-0 a1750 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1750 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1750. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 1750. cost=None src=-" ])
   ;
   check "D1750 29 step usage"
     (slice1750 224 232 =
      [
        "Ok[2] Text_start text-0 | Text_delta text-0 a1750 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1750 ;; Ok[2] Reasoning_end reasoning-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1750 ;; Ok[2] Text_end text-0 | Finish unknown raw=stop1750 usage=None ;; finish: Ok[1] Finish unknown raw=stop1750 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1750 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.75 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.75 src=provider";
        "Ok[2] Tool_input_start d1750 g1750 | Tool_input_delta d1750 g1750 {\"y\":1750} ;; Ok[3] Tool_input_end d1750 g1750 | Tool_call d1750 g1750 {\"y\":1750} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1750 f1750 | Tool_input_delta c1750 f1750 {} | Tool_input_delta c1750 f1750 {} ;; Ok[3] Tool_input_end c1750 f1750 | Tool_input_error c1750 f1750 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1750 30 step tools"
     (slice1750 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1750 f1750 | Tool_input_delta c1750 f1750 [1750 ;; Ok[3] Tool_input_end c1750 f1750 | Tool_input_error c1750 f1750 raw=[1750 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1750 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1750 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1750 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1750 status=None code=None body=Some {\"error\":{\"message\":\"boom1750\"}} http=None retry=None cause=None" ])
   ;
   check "D1750 31 sse"
     (slice1750 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1750 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1750 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1750";
        "g1750";
        "";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1750\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"description\":\"d\",\"parameters\":{\"type\":\"object\",\"properties\":{\"input\":{\"type\":\"string\"}},\"required\":[\"input\"]},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1750\",\"input\":\"bye1750\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1750\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1750 32 tail"
     (slice1750 248 256 =
      [
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[{\"a1750\":3500},\"y1750\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1750 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late3500 status=None code=None body=Some {\"error\":{\"message\":\"late3500\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=None out=Some 1750. nonc=None cr=None cw=None rs=None tot=Some 1750. cost=Some 17.5 src=provider";
        "unknown";
        "ogg;codecs=opus";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"cap1750\"},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}";
        "{\"model\":\"m1750\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1750\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":true}" ]))
  ;
  (* D1751 Provider_gemini four-hundred-thirteenth
     deep boundary remainder: rotation D1748
     Provider_gemini four-hundred-twelfth/D1749
     Ai_core four-hundred-thirteenth/D1750
     Provider_openai four-hundred-thirteenth, this
     Provider_gemini four-hundred-thirteenth, next
     D1752 Ai_core four-hundred-fourteenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1748-D1750 delivered awaiting
     muse booking, no pause.
     explore measured Provider_gemini
     1117 lines with four hundred and twelve prior
     faces still has a full remainder (181/256
     values differ from D1748 after rotation
     numeric normalization, generic-numeric
     164/256), so Provider_gemini
     four-hundred-thirteenth is taken. Pins flipped
     spellings/shapes (1751/3502 numerics, gen1751
     flips 215/215 gen574 pairs forward a->b,
     same base as D1745 direction, opposite D1748,
     measured forward missing 0
     reverse missing 212,
     four-tier forward+single best 0 pair89
     reverse+single best 211 pair0,
     unique no-exception zero tier forward,
     no-exception tier applied,
     no exception:
     gemini-2.050/gemini-2.500 present
     x1 each in body1748, forward flip removes them
     and reintroduces gemini-2.055/gemini-2.505;
     16384/16383/65536/65537 present, forward flip
     reintroduces 32768/32767/131072/131073;
     trailing gemini-2.5.17480 in body1748,
     ren+forward-flip lands gemini-2.5.17511;
     pi/e/DBL_MAX/DBL_MIN absent and
     placeholder-protected, compound 1748.1748
     and 3496.1748 forms placeholder-guarded in ren,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/1/2/n/r/t,
     numeric-derived ren, see gen1751.py):
     path/consts/legacy/omits/fit/escape/tool/
     media/contents/calls/generation/body/error/
     finish/filtered/usage/continued/parser/seq/
     sse shapes opposite the D1748 spellings.
     (1751/3502 numerics pinned as-is).
     codemode skipped. Explore-first against the
     verbatim lib copy (probe/explore.out, 256 values).
     Residuals pinned as-is
     for muse ruling: report.md. *)
  (let module M1751 = struct
   module G1751 = Provider_gemini let js1751 = Provider_openai.json_to_string let obj1751 f1751 = Message.Object f1751
   let str1751 s1751 = Message.String s1751 let b1751 = string_of_bool
   let asset1751 source1751 media_type1751 : Ai_core.Media.asset = { source = source1751; media_type = media_type1751 }
   let url1751 url media_type1751 = asset1751 (Ai_core.Media.Url { url; media_type = None; expires_at = None })
   media_type1751 let ref1751 provider id media_type1751 =
   asset1751 (Ai_core.Media.Ref { provider; id; media_type = None }) media_type1751 let b64_1751 data media_type1751 =
   asset1751 (Ai_core.Media.Base64 { data; media_type = media_type1751 }) media_type1751
   let bytes1751 data media_type1751 = asset1751 (Ai_core.Media.Bytes { data; media_type = media_type1751 })
   media_type1751 let try1751 f1751 = try js1751 (f1751 ()) with Failure m1751 -> "Failure: " ^ m1751
   let req1751 ?(model1751 = "gemini-3-pro") msgs1751 =
   G1751.default_request ~provider:"google" ~model:model1751 msgs1751 let contents1751 ?model1751 msgs1751 =
   js1751 (Message.Array (G1751.lower_contents (req1751 ?model1751 msgs1751))) let call1751 id1751 name1751 ?signature1751
   ?(input1751 = obj1751 [ ("a", Message.Int 1) ]) () : G1751.tool_call =
   { id = id1751; name = name1751; input = input1751; signature = signature1751 }
   let asst1751 ?(text1751 = "") ?text_signature1751 ?reasoning1751 ?reasoning_signature1751 ?(tool_calls1751 = []) () =
   G1751.Assistant { text = text1751; text_signature = text_signature1751;
   reasoning = reasoning1751; reasoning_signature = reasoning_signature1751; tool_calls = tool_calls1751 }
   let mcp1751 asset1751 = Ai_core.Content_part.Media { asset = asset1751; filename = None; native = None }
   let tcp1751 t1751 = Ai_core.Content_part.Text t1751 let tool1751 name1751 : G1751.tool =
   Provider_openai.make_tool ~name:name1751 ~description:("d-" ^ name1751)
   ~input_schema:(obj1751 [ ("type", str1751 "object") ]) () let err1751 (e1751 : Provider_openai.error) =
   Printf.sprintf "problem=%s message=%s status=%s code=%s body=%s cause=%s" e1751.problem e1751.message
   (match e1751.status with None -> "-" | Some i1751 -> string_of_int i1751) (Option.value e1751.code ~default:"-")
   (Option.value e1751.body ~default:"-") (Option.value e1751.cause ~default:"-") let native1751 = function
   | None -> "None" | Some l1751 -> String.concat "," (List.map (fun (k1751, v1751) -> k1751 ^ "=" ^ js1751 v1751) l1751)
   let usage1751 = function | None -> "None" | Some u1751 -> Printf.sprintf
   "in=%s out=%s noncached=%s cached=%s reasoning=%s total=%s cost=%s src=%s" (match u1751.Turn.inputTokens with
   | None -> "-" | Some f1751 -> string_of_float f1751) (match u1751.outputTokens with
   | None -> "-" | Some f1751 -> string_of_float f1751) (match u1751.nonCachedInputTokens with
   | None -> "-" | Some f1751 -> string_of_float f1751) (match u1751.cacheReadInputTokens with
   | None -> "-" | Some f1751 -> string_of_float f1751) (match u1751.reasoningTokens with
   | None -> "-" | Some f1751 -> string_of_float f1751) (match u1751.totalTokens with
   | None -> "-" | Some f1751 -> string_of_float f1751) (match u1751.cost_usd with
   | None -> "-" | Some f1751 -> string_of_float f1751) (Option.value u1751.cost_source ~default:"-")
   let norm_id1751 id1751 = if String.length id1751 > 5 && String.sub id1751 0 5 = "tool_" then "tool_GEN" else id1751
   let ev1751 = function | Turn.Text_start t1751 -> "Text_start " ^ t1751.id | Turn.Text_delta t1751 ->
   "Text_delta " ^ t1751.id ^ " " ^ t1751.text ^ " native=" ^ native1751 t1751.native
   | Turn.Text_end t1751 -> "Text_end " ^ t1751.id ^ " native=" ^ native1751 t1751.native
   | Turn.Reasoning_start t1751 -> "Reasoning_start " ^ t1751.id | Turn.Reasoning_delta t1751 ->
   "Reasoning_delta " ^ t1751.id ^ " " ^ t1751.text ^ " native=" ^ native1751 t1751.native | Turn.Reasoning_end t1751 ->
   "Reasoning_end " ^ t1751.id ^ " native=" ^ native1751 t1751.native | Turn.Tool_call t1751 ->
   "Tool_call " ^ norm_id1751 t1751.id ^ " " ^ t1751.name ^ " " ^ js1751 t1751.input
   ^ " native=" ^ native1751 t1751.native | Turn.Finish t1751 ->
   "Finish " ^ Turn.finish_reason_to_string t1751.finish.reason
   ^ " raw=" ^ Option.value t1751.finish.raw ~default:"-" ^ " usage=" ^ usage1751 t1751.usage
   ^ " native=" ^ native1751 t1751.native | Turn.Raw r1751 -> "Raw " ^ js1751 r1751 | _ -> "Other" let evs1751 = function
   | Error e1751 -> "Error " ^ err1751 e1751 | Ok es1751 -> Printf.sprintf "Ok[%d] %s" (List.length es1751)
   (String.concat " | " (List.map ev1751 es1751))
   let step1_1751 payload1751 = evs1751 (G1751.step (G1751.create_parser ()) payload1751) let seq1751 payloads1751 =
   let parser1751 = G1751.create_parser () in
   let steps1751 = List.map (fun p1751 -> evs1751 (G1751.step parser1751 p1751)) payloads1751 in
   String.concat " ;; " steps1751 ^ " ;; finish: " ^ evs1751 (Ok (G1751.finish_events parser1751))
   let seqnr1751 items1751 = let parser1751 = G1751.create_parser () in let steps1751 = List.map (fun item1751 ->
   match item1751 with | `S s1751 -> evs1751 (G1751.step parser1751 s1751)
   | `N -> "next:" ^ evs1751 (Ok (G1751.next_request parser1751))) items1751 in String.concat " ;; " steps1751
   ^ " ;; finish: " ^ evs1751 (Ok (G1751.finish_events parser1751)) let cand1751 parts1751 = Printf.sprintf
   {|{"candidates":[{"content":{"role":"model","parts":[%s]}}]}|} parts1751 let gen1751 r1751 =
   js1751 (Option.value (G1751.generation_config r1751) ~default:Message.Null)
   let body1751 r1751 = js1751 (G1751.body r1751) let contains1751 needle1751 hay1751 =
   let n1751 = String.length needle1751 and h1751 = String.length hay1751 in let rec go1751 i1751 = i1751 + n1751 <= h1751
   && (String.sub hay1751 i1751 n1751 = needle1751 || go1751 (i1751 + 1)) in go1751 0 let collected1751 = ref []
   let p1751 _label1751 value1751 = let buf1751 = Buffer.create (String.length value1751) in String.iter (function
   | '\n' -> Buffer.add_string buf1751 "\\n" | '\t' -> Buffer.add_string buf1751 "\\t"
   | '\r' -> Buffer.add_string buf1751 "\\r" | c1751 -> Buffer.add_char buf1751 c1751) value1751;
   collected1751 := Buffer.contents buf1751 :: !collected1751
   let () =
   (* A path consts (8) *)
   p1751 "path slash" (G1751.path "m1751;x"); p1751 "path paren" (G1751.path "m1751(y)");
   p1751 "path star" (G1751.path "m1751&x"); p1751 "path dquote" (G1751.path "m1751%q");
   p1751 "path models nested" (G1751.path "models//m1751");
   p1751 "consts base sentinel min" (G1751.skip_thought_signature_validator ^ "|" ^ string_of_int (G1751.min_thinking_budget + 3502)
   ^ "|" ^ G1751.default_base_url);
   p1751 "native keys order" (String.concat ";" (List.rev G1751.native_keys));
   p1751 "lower starts edges" (G1751.lower "GeMiNi1751" ^ " " ^ b1751 (G1751.starts_with "gemini-1751" "gemini")
   ^ " " ^ b1751 (G1751.starts_with "" "") ^ " " ^ b1751 (G1751.starts_with "g1751" "g1751x"));
   (* B legacy routing (16) *)
   List.iter (fun m -> p1751 ("routes " ^ m) (b1751 (G1751.routes_legacy_tool_media m)))
   [ "gemini-2.5-flash.1751"; "gemini-2.5-pro-1751x"; "gemini-2.5-flash_1751"; "gemini-2.5;1751";
   "gemini-2.5,1751"; "gemini-2.5(1751)"; "gemini-2.5[1751]"; "gemini-2.5<1751>";
   "gemini-2.5.17511"; "gemini-2.52"; "gemini-2.505"; "gemini-2.055";
   "gemini-2.5-live-flash1751"; "gemini-live1751-2.5"; "Gemini-2.5-Pro1751"; "gemini-2.5\t1751" ];
   (* C omits ids (16) *)
   List.iter (fun m -> p1751 ("omits " ^ m) (b1751 (G1751.omits_function_call_ids m)))
   [ "gemini-7"; "gemini-16"; "gemini-17"; "gemini-22";
   "gemini-1751x"; "gemini-00004"; "gemini-live-7"; "gemini-live-15";
   "gemini-live-1751-pro"; "gemma-6"; "gemini-3502"; "gemini-1751 ";
   "gemini-3.0000"; "gemini-32-pro"; "gemini-3-pro1751"; "gemini-live-3-pro-1751" ];
   (* D fit budget (12) *)
   List.iter (fun (b, m) -> p1751 (Printf.sprintf "fit %d %s" b
   (match m with None -> "none" | Some v -> string_of_int v)) (string_of_int (G1751.fit_thinking_budget b m)))
   [ (3502, Some 1751); (1751, Some 3502); (1751, Some 576); (1751, Some 566);
   (32768, None); (32767, None); (-1751, Some 1751); (5, Some 1751);
   (1751, Some (-3502)); (131072, Some 131072); (131073, None); (11, Some 17) ];
   (* E escape wrap text tool config (16) *)
   p1751 "escape quotes" (G1751.escape_system_update_text "\"1751\"&<>");
   p1751 "escape double amp" (G1751.escape_system_update_text "&quot;1751&quot;");
   p1751 "wrap space only" (String.escaped (G1751.wrap_system_update " \t "));
   p1751 "wrap crlf" (String.escaped (G1751.wrap_system_update "\ra1751\nb1751"));
   p1751 "text part sig empty" (js1751 (G1751.text_part ~signature:" " "v1751 "));
   p1751 "text part empty sig" (js1751 (G1751.text_part ~signature:"s1751" ""));
   p1751 "lower tool schema string" (js1751 (G1751.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Array [ str1751 "1751" ]) ())));
   p1751 "lower tool schema null" (js1751 (G1751.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(Message.Bool false) ())));
   p1751 "lower tool schema float" (js1751 (G1751.lower_tool
   (Provider_openai.make_tool ~name:"f" ~description:"d" ~input_schema:(str1751 "1751") ())));
   p1751 "tool config required" (js1751 (G1751.lower_tool_config (G1751.Function "f1751 ")));
   p1751 "tool config none" (js1751 (G1751.lower_tool_config G1751.Auto));
   p1751 "tool config function spaces" (js1751 (G1751.lower_tool_config (G1751.Function " f1751")));
   p1751 "escape unicode lt" (G1751.escape_system_update_text "\240\159\152\128&1751");
   p1751 "wrap nested tags" (G1751.wrap_system_update "<<1751>>");
   p1751 "lower tool desc empty" (js1751 (G1751.lower_tool
   (Provider_openai.make_tool ~name:"f1751" ~description:"" ~input_schema:(obj1751 [ ("type", str1751 "string1751") ]) ())));
   p1751 "lower content part text" (js1751 (G1751.lower_content_part (tcp1751 " ")));
   (* F media part (16) *)
   p1751 "media video Gs mixed" (try1751 (fun () -> G1751.media_part (url1751 "gs://b1751/v1751.avi" "video/x-msvideo")));
   p1751 "media image https url" (try1751 (fun () -> G1751.media_part (url1751 "https://h1751/i1751.gif?x=1751" "image/gif")));
   p1751 "media pdf http url" (try1751 (fun () -> G1751.media_part (url1751 "http://h1751/a1751.wav" "audio/wav")));
   p1751 "media data uri video" (try1751 (fun () -> G1751.media_part (url1751 "data:audio/mpeg;base64,AA1751" "audio/mpeg")));
   p1751 "media ref google video" (try1751 (fun () -> G1751.media_part (ref1751 "google" "files/1751" "image/png")));
   p1751 "media bytes wav" (try1751 (fun () -> G1751.media_part (bytes1751 "\137PNG1751" "image/png")));
   p1751 "media b64 pdf" (try1751 (fun () -> G1751.media_part (b64_1751 "AA1751" "application/json")));
   p1751 "media url audio mp3" (try1751 (fun () -> G1751.media_part (url1751 "gs://b1751/a1751.mp3" "audio/mpeg")));
   p1751 "media type svg" (try1751 (fun () -> G1751.media_part (b64_1751 "AA1751" "image/bmp")));
   p1751 "media type empty" (try1751 (fun () -> G1751.media_part (b64_1751 "====" "image/png")));
   p1751 "media type slash only" (try1751 (fun () -> G1751.media_part (b64_1751 "AA1751" "/png")));
   p1751 "media bytes empty video" (try1751 (fun () -> G1751.media_part (bytes1751 "" "audio/ogg")));
   p1751 "media ref other provider" (try1751 (fun () -> G1751.media_part (ref1751 "anthropic" "file-1751" "application/pdf")));
   p1751 "media gs pdf url" (try1751 (fun () -> G1751.media_part (url1751 "gs://b1751/d1751.csv" "text/csv")));
   p1751 "media b64 webp" (try1751 (fun () -> G1751.media_part (b64_1751 "AA1751" "image/x-icon")));
   p1751 "media video gs query" (try1751 (fun () -> G1751.media_part (url1751 "gs://b1751/v1751.mp4?x=1751#y" "video/mp4")));
   (* G contents basic system (20) *)
   p1751 "contents system only" (contents1751 [ G1751.System "s1751"; G1751.System "t1751"; G1751.System "u1751" ]);
   p1751 "contents user assistant" (contents1751 [ G1751.User "u1751"; G1751.User "v1751" ]);
   p1751 "contents reasoning sig" (contents1751 [ asst1751 ~reasoning1751:"r1751" () ]);
   p1751 "contents text sig reasoning sig" (contents1751 [ asst1751 ~text1751:"t1751" ~reasoning1751:"r1751" () ]);
   p1751 "contents user content media only" (contents1751
   [ G1751.User_content [ mcp1751 (b64_1751 "AA1751" "image/png"); tcp1751 "x1751" ] ]);
   p1751 "contents assistant content text only" ((try contents1751 [ G1751.Assistant_content [ mcp1751 (b64_1751 "AA1751" "image/png") ] ] with Failure m1751 -> "Failure: " ^ m1751));
   p1751 "contents result then assistant" (contents1751
   [ G1751.Tool_result { id = "c1751"; name = "f"; content = "r1751" }; asst1751 ~text1751:"a1751" () ]);
   p1751 "contents system user system user" (contents1751
   [ G1751.System "s1751"; asst1751 ~text1751:"a1751" (); G1751.System "t1751" ]);
   p1751 "contents reasoning sig only empty" (contents1751 [ asst1751 ~text_signature1751:"ts1751" ~reasoning_signature1751:"rs1751" () ]);
   p1751 "contents empty assistant" (contents1751 [ G1751.User "" ]);
   p1751 "contents user spaces" (contents1751 [ G1751.System "" ]);
   p1751 "contents system tab merge" (contents1751 [ G1751.User "\r1751\t" ]);
   p1751 "contents two results diff" (contents1751
   [ G1751.Tool_result { id = "c1"; name = "f"; content = "r1751" };
   G1751.Tool_result { id = "c2"; name = "f"; content = "s1751" } ]);
   p1751 "contents user content empty" (contents1751 [ G1751.User_content [] ]);
   p1751 "contents assistant content empty" (contents1751 [ G1751.Assistant_content [] ]);
   p1751 "contents live3 call keep" (contents1751 ~model1751:"gemini-4-pro"
   [ asst1751 ~tool_calls1751:[ call1751 "id1751" "f" () ] () ]);
   p1751 "contents gemini2 call omit" (contents1751 ~model1751:"gemini-2-flash"
   [ asst1751 ~tool_calls1751:[ call1751 "id1751" "f" () ] () ]);
   p1751 "contents user emoji" (contents1751 [ G1751.System "\240\159\152\1281751 & \"q\"" ]);
   p1751 "contents system tags" (contents1751 [ G1751.User " 1751 " ]);
   p1751 "contents assistant text spaces" (contents1751 [ asst1751 ~reasoning1751:"\n1751\t" () ]);
   (* H calls results tool content (24) *)
   p1751 "calls four unsigned" (contents1751 [ asst1751 ~tool_calls1751:
   [ call1751 "c1" "a" ~signature1751:"s1" (); call1751 "c2" "b" ~signature1751:"s2" () ] () ]);
   p1751 "calls signed first only" (contents1751 [ asst1751 ~tool_calls1751:
   [ call1751 "c1" "a" (); call1751 "c2" "b" (); call1751 "c3" "c" ~signature1751:"s1751" () ] () ]);
   p1751 "calls signed last only" (contents1751 [ asst1751 ~tool_calls1751:
   [ call1751 "c1" "a" ~signature1751:" " (); call1751 "c2" "b" ~signature1751:"\t" () ] () ]);
   p1751 "call input string" (contents1751 [ asst1751 ~tool_calls1751:[ call1751 "c1751" "f" ~input1751:(str1751 "1751") () ] () ]);
   p1751 "call input int" (contents1751 [ asst1751 ~tool_calls1751:[ call1751 "c1751" "f" ~input1751:(Message.Int 1751) () ] () ]);
   p1751 "call input bool" (contents1751 [ asst1751 ~tool_calls1751:[ call1751 "c1751" "f" ~input1751:(Message.Bool true) () ] () ]);
   p1751 "call input nested array" (contents1751 [ asst1751 ~tool_calls1751:[ call1751 "c1751" "f"
   ~input1751:(Message.Array [ Message.Int 1751; str1751 "x1751" ]) () ] () ]);
   p1751 "result spaces content" (contents1751 [ G1751.Tool_result { id = "c1751"; name = "f"; content = " " } ]);
   p1751 "result json like" (contents1751 [ G1751.Tool_result { id = "c1751"; name = "f"; content = "{\"x\":1751}" } ]);
   p1751 "results same id diff name" (contents1751
   [ G1751.Tool_result { id = "c1751"; name = "f"; content = "r1751" };
   G1751.Tool_result { id = "c1751"; name = "g"; content = "r1751" } ]);
   p1751 "tool content media only modern" (contents1751 [ G1751.Tool_result_content { id = "c1751"; name = "f";
   content = [ mcp1751 (b64_1751 "AA1751" "image/png") ] } ]);
   p1751 "tool content legacy text only" (contents1751 ~model1751:"gemini-2.5-pro"
   [ G1751.Tool_result_content { id = "c1751"; name = "f"; content = [ tcp1751 "a1751"; mcp1751 (b64_1751 "AA1751" "image/png") ] } ]);
   p1751 "pending flush by user" ((try contents1751 [ G1751.Tool_result_content { id = "c1751"; name = "f";
   content = [ mcp1751 (url1751 "gs://b1751/v1751.mp4" "video/mp4") ] }; asst1751 ~text1751:"next1751" () ] with Failure m1751 -> "Failure: " ^ m1751));
   p1751 "pending flush by result" (contents1751 [ G1751.Tool_result_content { id = "c1751"; name = "f";
   content = [ mcp1751 (b64_1751 "AA1751" "image/png") ] };
   G1751.User "u1751" ]);
   p1751 "result omit gemini2" (contents1751 ~model1751:"gemini-2.5-flash"
   [ G1751.Tool_result { id = "c1751"; name = "f"; content = "r1751" } ]);
   p1751 "result keep gemini3" (contents1751 ~model1751:"gemini-4-pro"
   [ G1751.Tool_result { id = "c1751"; name = "f"; content = "r1751" } ]);
   p1751 "call name unicode" (contents1751 [ asst1751 ~tool_calls1751:[ call1751 "c1751" "f1751/g" () ] () ]);
   p1751 "call id spaces" (contents1751 [ asst1751 ~tool_calls1751:[ call1751 " c1751 " "f1751" () ] () ]);
   p1751 "result name empty" (contents1751 [ G1751.Tool_result { id = "c1751"; name = ""; content = "r1751" } ]);
   p1751 "tool content three texts" (contents1751 [ G1751.Tool_result_content { id = "c1751"; name = "f";
   content = [ mcp1751 (b64_1751 "AA1751" "image/png"); mcp1751 (b64_1751 "BB1751" "image/jpeg") ] } ]);
   p1751 "tool content media text media" (contents1751 [ G1751.Tool_result_content { id = "c1751"; name = "f";
   content = [ tcp1751 "pre1751"; mcp1751 (b64_1751 "AA1751" "image/png") ] } ]);
   p1751 "tool content legacy bytes text" ((try contents1751 ~model1751:"gemini-2.5-flash"
   [ G1751.Tool_result_content { id = "c1751"; name = "f"; content =
   [ tcp1751 "head1751"; mcp1751 (url1751 "gs://b1751/a1751.mp3" "audio/mpeg") ] } ] with Failure m1751 -> "Failure: " ^ m1751));
   p1751 "tool content modern ref inline" ((try contents1751 [ G1751.Tool_result_content { id = "c1751"; name = "f";
   content = [ mcp1751 (ref1751 "google" "files/1751" "image/png"); tcp1751 "cap1751" ] } ] with Failure m1751 -> "Failure: " ^ m1751));
   p1751 "calls text reasoning calls" (contents1751 [ asst1751 ~text1751:"t1751"
   ~tool_calls1751:[ call1751 "c1" "a" () ] () ]);
   (* I generation body (28) *)
   let req0 = req1751 [ G1751.User "hi1751" ] in
   p1751 "gen temp zero" (gen1751 { req0 with temperature = Some 1.751 });
   p1751 "gen temp negative" (gen1751 { req0 with temperature = Some (-1.) });
   p1751 "gen top p one" (gen1751 { req0 with top_p = Some 1. });
   p1751 "gen top k zero" (gen1751 { req0 with top_k = Some 0 });
   p1751 "gen seed negative" (gen1751 { req0 with seed = Some (-1751) });
   p1751 "gen max zero" (gen1751 { req0 with max_tokens = Some 0 });
   p1751 "gen penalties zero" (gen1751 { req0 with frequency_penalty = Some (-1.751); presence_penalty = Some 1.751 });
   p1751 "gen stop empty list" (gen1751 { req0 with stop = Some [ ""; "" ] });
   p1751 "gen stop one empty" (gen1751 { req0 with stop = Some [ "a1751"; "a1751"; "b1751" ] });
   p1751 "gen budget zero" (gen1751 { req0 with options = { G1751.default_options with thinking_config =
   Some { G1751.thinking_budget = Some 0; include_thoughts = None; thinking_level = Some "low" } } });
   p1751 "gen budget negative" (gen1751 { req0 with options = { G1751.default_options with thinking_config =
   Some { G1751.thinking_budget = Some (-1751); include_thoughts = Some true; thinking_level = Some "medium" } } });
   p1751 "gen include false" (gen1751 { req0 with options = { G1751.default_options with thinking_config =
   Some { G1751.thinking_budget = Some 32768; include_thoughts = Some false; thinking_level = Some "minimal" } } });
   p1751 "gen level high" (gen1751 { req0 with options = { G1751.default_options with thinking_config =
   Some { G1751.thinking_budget = None; include_thoughts = None; thinking_level = Some "low1751" } } });
   p1751 "gen level High caps" (gen1751 { req0 with options = { G1751.default_options with thinking_config =
   Some { G1751.thinking_budget = None; include_thoughts = None; thinking_level = Some "LOW" } } });
   p1751 "gen level empty" (gen1751 { req0 with options = { G1751.default_options with thinking_config =
   Some { G1751.thinking_budget = None; include_thoughts = None; thinking_level = Some "" } } });
   p1751 "body cached spaces" (body1751 { req0 with options = { G1751.default_options with cached_content = Some "cachedContents/abc1751" } });
   p1751 "body tier flex" (body1751 { req0 with options = { G1751.default_options with service_tier = Some "flex1751" } });
   p1751 "body tier unknown" (body1751 { req0 with options = { G1751.default_options with service_tier = Some "priority" } });
   p1751 "body labels empty key val" (body1751 { req0 with options = { G1751.default_options with
   labels = [ ("", "v1751"); ("k1751", "") ] } });
   p1751 "body safety array" (body1751 { req0 with options = { G1751.default_options with
   safety_settings = Some (Message.Array []) } });
   p1751 "body safety null" (body1751 { req0 with options = { G1751.default_options with
   safety_settings = Some Message.Null } });
   p1751 "body safety int" (body1751 { req0 with options = { G1751.default_options with
   safety_settings = Some (Message.Int 1751) } });
   p1751 "body system one empty" (body1751 { req0 with system = [ ""; "" ] });
   p1751 "body tools two" (body1751 { req0 with tools = [ tool1751 "f1751"; tool1751 "g1751" ] });
   p1751 "body choice required no tools" (body1751 { req0 with tool_choice = Some G1751.Auto });
   p1751 "body choice auto tools" (body1751 { req0 with tools = [ tool1751 "f1751" ]; tool_choice = Some (G1751.Function "f1751") });
   p1751 "body model legacy" (body1751 (req1751 ~model1751:"gemini-2.0-flash" [ G1751.User "hi1751" ]));
   p1751 "gen all fields" (gen1751 { req0 with max_tokens = Some 3502; temperature = Some (-0.);
   top_p = Some 2.; top_k = Some (-1); seed = Some 1751; stop = Some [ "x1751" ] });
   (* J error of event (16) *)
   let eoe s = err1751 (G1751.error_of_event (match Stream.Json.parse_opt s with Some j -> j | None -> Message.Null)) in
   p1751 "err code 400 plain" (eoe {|{"error":{"message":"ia1751","code":400,"status":"INVALID_ARGUMENT"}}|});
   p1751 "err code 401" (eoe {|{"error":{"message":"ua1751","code":401,"status":"UNAUTHENTICATED"}}|});
   p1751 "err code 403 plain" (eoe {|{"error":{"message":"pd1751","code":403}}|});
   p1751 "err code 429 plain" (eoe {|{"error":{"message":"rl1751","code":429}}|});
   p1751 "err code 500 plain" (eoe {|{"error":{"message":"int1751","code":500}}|});
   p1751 "err code 502" (eoe {|{"error":{"message":"bg1751","code":502}}|});
   p1751 "err code 503 no status" (eoe {|{"error":{"message":"de1751","code":504,"status":"DEADLINE_EXCEEDED"}}|});
   p1751 "err code 400 invalid arg" (eoe {|{"error":{"message":"cc1751","code":499}}|});
   p1751 "err message empty" (eoe {|{"error":{"message":"","code":400}}|});
   p1751 "err code string numeric" (eoe {|{"error":{"message":"m1751","code":"429"}}|});
   p1751 "err code float" (eoe {|{"error":{"message":"m1751","code":400.5}}|});
   p1751 "err null fields" (eoe {|{"error":[]}|});
   p1751 "err empty object" (eoe {|{"error":1751}|});
   p1751 "err details message" (eoe {|{"error":{"message":"m1751","code":400,"details":[{"x":1751}]}}|});
   p1751 "err status lowercase" (eoe {|{"error":{"message":"m1751","code":400,"status":"invalid_argument"}}|});
   p1751 "err top level string" (eoe {|"e1751"|});
   (* K finish mapping (20) *)
   let fin r tc = Turn.finish_reason_to_string (G1751.map_finish_reason r tc) in
   p1751 "fin stop no tools" (fin (Some "STOP") false);
   p1751 "fin max tokens tools" (fin (Some "MAX_TOKENS") true);
   p1751 "fin safety no tools" (fin (Some "SAFETY") true);
   p1751 "fin recitation" (fin (Some "RECITATION") false);
   p1751 "fin blocklist" (fin (Some "BLOCKLIST") true);
   p1751 "fin prohibited content" (fin (Some "PROHIBITED_CONTENT") false);
   p1751 "fin spii" (fin (Some "SPII") false);
   p1751 "fin image prohibited" (fin (Some "IMAGE_PROHIBITED_CONTENT") false);
   p1751 "fin image other" (fin (Some "IMAGE_OTHER") true);
   p1751 "fin other" (fin (Some "OTHER") false);
   p1751 "fin unspecified no tools" (fin None false);
   p1751 "terminal stop" (match G1751.terminal_finish_reason (Some "MAX_TOKENS") with None -> "none" | Some s -> s);
   p1751 "terminal max tokens" (match G1751.terminal_finish_reason (Some "RECITATION") with None -> "none" | Some s -> s);
   p1751 "terminal other" (match G1751.terminal_finish_reason (Some "BLOCKLIST") with None -> "none" | Some s -> s);
   p1751 "terminal none" (match G1751.terminal_finish_reason None with None -> "none" | Some s -> s);
   p1751 "filtered recitation" (b1751 (G1751.content_filtered (Some "IMAGE_SAFETY")));
   p1751 "filtered blocklist" (b1751 (G1751.content_filtered (Some "SPII")));
   p1751 "filtered spii" (b1751 (G1751.content_filtered (Some "BLOCKLIST")));
   p1751 "filtered none" (b1751 (G1751.content_filtered (Some "MAX_TOKENS")));
   p1751 "filter lists lengths" (Printf.sprintf "%d/%d/%d" (List.length G1751.content_filter_reasons)
   (List.length G1751.error_finish_reasons) (List.length G1751.recoverable_finish_reasons));
   (* L usage continued (20) *)
   let mu s = usage1751 (G1751.map_usage (Stream.Json.parse_opt s)) in
   p1751 "usage prompt only" (mu {|{"promptTokenCount":3502,"candidatesTokenCount":1751}|});
   p1751 "usage candidates only" (mu {|{"candidatesTokenCount":3502,"thoughtsTokenCount":1751}|});
   p1751 "usage total only" (mu {|{"totalTokenCount":3502,"promptTokenCount":1751}|});
   p1751 "usage thoughts only" (mu {|{"promptTokenCount":1751,"cachedContentTokenCount":3502,"thoughtsTokenCount":1751}|});
   p1751 "usage cached only" (mu {|{"toolUsePromptTokenCount":1751,"thoughtsTokenCount":1751,"candidatesTokenCount":1751}|});
   p1751 "usage tooluse only" (mu {|{"promptTokenCount":-1751,"candidatesTokenCount":1751}|});
   p1751 "usage negative prompt" (mu {|{"totalTokenCount":1751.9,"promptTokenCount":3502.5}|});
   p1751 "usage float counts" (mu {|{"promptTokenCount":1751,"cost":1751}|});
   p1751 "usage cost string" (mu {|{"trafficType":"ON_DEMAND1751","promptTokenCount":1751}|});
   p1751 "usage empty object" (mu {|null|});
   p1751 "usage null json" (mu {|{"promptTokenCount":1751,"candidatesTokenCount":1751,"totalTokenCount":3502,"cachedContentTokenCount":1751,"thoughtsTokenCount":1751,"toolUsePromptTokenCount":1751,"cost":1.751}|});
   p1751 "usage extra fields" (mu {|{"candidatesTokenCount":1751,"totalTokenCount":1751}|});
   let cont ss = usage1751 (G1751.map_continued_usage (List.map
   (fun s -> match Stream.Json.parse_opt s with | Some j -> j | None -> Message.Null) ss)) in
   p1751 "continued empty" (cont [ {|{"candidatesTokenCount":1751,"cost":2.751}|} ]);
   p1751 "continued single" (cont [ {|{"promptTokenCount":1751,"candidatesTokenCount":5}|}; {|{"promptTokenCount":3502,"candidatesTokenCount":6}|}; {|{"promptTokenCount":1751,"candidatesTokenCount":7}|} ]);
   p1751 "continued three cost" (cont
   [ {|{"promptTokenCount":1751,"cachedContentTokenCount":100,"candidatesTokenCount":1}|};
   {|{"cachedContentTokenCount":50,"candidatesTokenCount":2}|} ]);
   p1751 "continued prompt last diff" (cont
   [ {|{"thoughtsTokenCount":1751,"totalTokenCount":3502}|}; {|{"thoughtsTokenCount":50,"totalTokenCount":1751}|} ]);
   p1751 "continued cached sum" (cont
   [ {|{"promptTokenCount":1751,"cost":1.751}|}; {|{"promptTokenCount":3502,"cost":0.444}|} ]);
   p1751 "continued thoughts none" (cont
   [ {|{"candidatesTokenCount":1751}|}; {|{"candidatesTokenCount":3502}|} ]);
   p1751 "sum tokens empty" (match G1751.sum_tokens [ Some 3502.; Some (-1751.) ] with None -> "none" | Some f -> string_of_float f);
   p1751 "sum tokens single neg" (match G1751.sum_tokens [ None; Some 0. ] with
   None -> "none" | Some f -> string_of_float f);
   (* M parser step parts (28) *)
   p1751 "step text finish same" (seq1751
   [ {|{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":[{"text":"hi1751","thought":true}]}}]}|} ]);
   p1751 "step call finish same" (seq1751
   [ {|{"candidates":[{"finishReason":"MAX_TOKENS","content":{"role":"model","parts":[{"text":"pre1751"},{"functionCall":{"id":"c1751","name":"f","args":{"x":1751}}}]}}]}|} ]);
   p1751 "step reasoning only frame" (step1_1751 (cand1751 {|{"thoughtSignature":"ts1751"}|}));
   p1751 "step two calls same frame" (step1_1751 (cand1751
   {|{"functionCall":{"id":"c1","name":"f","args":{}}},{"functionCall":{"id":"c2","name":"g","args":{"y":1751}}}|}));
   p1751 "step thought sig only part" (step1_1751 (cand1751 {|{"text":"t1751","thought":true,"thoughtSignature":"sig1751"}|}));
   p1751 "step text empty no thought" (seq1751 [ cand1751 {|{"text":""}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1751 "step call args string" (step1_1751 (cand1751 {|{"functionCall":{"id":"c1751","name":"f","args":"1751"}}|}));
   p1751 "step call args int" (step1_1751 (cand1751 {|{"functionCall":{"id":"c1751","name":"f","args":[1751]}}|}));
   p1751 "step call args null" (step1_1751 (cand1751 {|{"functionCall":{"id":"c1751","name":"f","args":null}}|}));
   p1751 "step call args array" (step1_1751 (cand1751 {|{"functionCall":{"id":1751,"name":"f","args":{}}}|}));
   p1751 "step call id numeric" (step1_1751 (cand1751 {|{"functionCall":{"id":"c1751","name":1751,"args":{}}}|}));
   p1751 "step call name numeric" (step1_1751 (cand1751 {|{"functionCall":{"id":"c1751","name":"f"}}|}));
   p1751 "step executable code part" (step1_1751 (cand1751 {|{"executableCode":{"language":"PYTHON","code":"x=1751"}}|}));
   p1751 "step inline missing mime" (step1_1751 (cand1751 {|{"inlineData":{"data":"AA1751"}}|}));
   p1751 "step inline missing data" (step1_1751 (cand1751 {|{"inlineData":{"mimeType":"image/png","data":1751}}|}));
   p1751 "step file data part" (step1_1751 (cand1751 {|{"fileData":{"fileUri":"gs://b1751/v1751.mp4"}}|}));
   p1751 "step candidate index" (step1_1751
   {|{"candidates":[{"index":1,"finishReason":"SAFETY"}]}|});
   p1751 "step finish numeric" (seq1751 [ {|{"candidates":[{"finishReason":1751}]}|} ]);
   p1751 "step usage only frame" (seq1751 [ {|{"usageMetadata":"u1751"}|} ]);
   p1751 "step feedback other" (seq1751 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|} ]);
   p1751 "step error code string" (step1_1751 {|{"error":{"message":"m1751","code":503,"status":"UNAVAILABLE"}}|});
   p1751 "step candidates empty" (seq1751 [ {|{"candidates":[{}]}|} ]);
   p1751 "step candidates null" (seq1751 [ {|{"candidates":[1751]}|} ]);
   p1751 "step top array" (step1_1751 {|[]|});
   p1751 "step top number" (step1_1751 {|1751|});
   p1751 "step role MODEL caps" (step1_1751 {|{"candidates":[{"content":{"role":"model","parts":[{"text":"hi1751"}]}}]}|});
   p1751 "step text thought false" (step1_1751 (cand1751 {|{"text":"hi1751","thought":"true"}|}));
   p1751 "step text thought string" (step1_1751 (cand1751 {|{"text":"hi1751"},{"functionCall":{"id":"c1751","name":"f","args":{}},"thoughtSignature":"cs1751"}|}));
   (* N seq finish next sse (16) *)
   p1751 "seq text then error" (seq1751 [ cand1751 {|{"text":"hi1751","thought":true}|};
   {|{"candidates":[{"finishReason":"RECITATION"}]}|} ]);
   p1751 "seq call finish max" (seq1751 [ cand1751 {|{"functionCall":{"id":"c1751","name":"f","args":{}}}|};
   {|{"error":{"message":"m1751","code":500}}|} ]);
   p1751 "seq next before any" (seqnr1751 [ `N; `S {|{"text":"hi1751"}|}; `N ]);
   p1751 "seq next after finish" (seqnr1751 [ `S {|{"candidates":[{"finishReason":"STOP"}]}|}; `N; `S {|{"text":"late1751"}|} ]);
   p1751 "sse crlf" (evs1751 (G1751.parse_sse ("data: " ^ cand1751 {|{"text":"hi1751"}|} ^ "\r\n\r\n")));
   p1751 "sse multiline data" (evs1751 (G1751.parse_sse ("event: message1751\ndata: " ^ cand1751 {|{"text":"hi1751"}|} ^ "\n\n")));
   p1751 "sse done marker" (evs1751 (G1751.parse_sse "data: [DONE] \n\n"));
   p1751 "sse empty body" (evs1751 (G1751.parse_sse ": only1751\n\n"));
   p1751 "sse include raw error" (evs1751 (G1751.parse_sse ~include_raw:true
   "data: {\"error\":{\"message\":\"m1751\",\"code\":503}}\n\n"));
   p1751 "seq two finishes" (seq1751 [ {|{"candidates":[{"finishReason":"STOP"}]}|};
   {|{"candidates":[{"finishReason":"MAX_TOKENS"}]}|} ]);
   p1751 "seq feedback then finish" (seq1751 [ {|{"promptFeedback":{"blockReason":"BLOCKLIST"}}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1751 "seq usage twice finish" (seq1751
   [ {|{"usageMetadata":{"promptTokenCount":1751,"candidatesTokenCount":1}}|};
   {|{"usageMetadata":{"promptTokenCount":3502,"candidatesTokenCount":2},"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1751 "sse custom route valid" (evs1751 (G1751.parse_sse ~route:"vertex/generate1751"
   ("data: " ^ cand1751 {|{"text":"hi1751"}|} ^ "\n\n")));
   p1751 "sse custom metadata key" (evs1751 (G1751.parse_sse ~metadata_key:"vertex1751"
   ("data: " ^ cand1751 {|{"text":"hi1751"}|} ^ "\n\n")));
   p1751 "seq reasoning call sig" (seq1751 [ cand1751 {|{"text":"r1751","thought":true,"thoughtSignature":"rs1751"}|};
   cand1751 {|{"functionCall":{"id":"c1751","name":"f","args":{}},"thoughtSignature":"cs1751"}|};
   {|{"candidates":[{"finishReason":"STOP"}]}|} ]);
   p1751 "finish events empty parser" (evs1751 (Ok (G1751.finish_events (G1751.create_parser ()))))
   end in
   let all1751 = List.rev !M1751.collected1751 in
   let slice1751 a1751 b1751 =
     List.filteri (fun i1751 _ -> i1751 >= a1751 && i1751 < b1751) all1751
   in
   check "D1751 1 path consts"
     (slice1751 0 8 =
      [
        "/models/m1751;x:streamGenerateContent?alt=sse";
        "/models/m1751(y):streamGenerateContent?alt=sse";
        "/models/m1751&x:streamGenerateContent?alt=sse";
        "/models/m1751%q:streamGenerateContent?alt=sse";
        "/models/models//m1751:streamGenerateContent?alt=sse";
        "skip_thought_signature_validator|4014|https://generativelanguage.googleapis.com/v1beta";
        "thinkingConfig;serviceTier;safetySettings;cachedContent";
        "gemini1751 false true true" ])
   ;
   check "D1751 2 legacy suffix punct"
     (slice1751 8 16 =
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
   check "D1751 3 legacy version caps"
     (slice1751 16 24 =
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
   check "D1751 4 omits majors"
     (slice1751 24 32 =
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
   check "D1751 5 omits live gemma"
     (slice1751 32 40 =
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
   check "D1751 6 fit escape wrap"
     (slice1751 40 48 =
      [
        "875";
        "1751";
        "512";
        "512";
        "32768";
        "32767";
        "-1751";
        "5" ])
   ;
   check "D1751 7 escape tool schema"
     (slice1751 48 56 =
      [
        "512";
        "65536";
        "131073";
        "512";
        "\"1751\"&amp;&lt;&gt;";
        "&amp;quot;1751&amp;quot;";
        "<system-update>\\n \\t \\n</system-update>";
        "<system-update>\\n\\ra1751\\nb1751\\n</system-update>" ])
   ;
   check "D1751 8 tool config media"
     (slice1751 56 64 =
      [
        "{\"text\":\"v1751 \",\"thoughtSignature\":\" \"}";
        "{\"text\":\"\",\"thoughtSignature\":\"s1751\"}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":[\"1751\"]}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":false}";
        "{\"name\":\"f\",\"description\":\"d\",\"parametersJsonSchema\":\"1751\"}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1751 \"]}}";
        "{\"functionCallingConfig\":{\"mode\":\"AUTO\"}}";
        "{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\" f1751\"]}}" ])
   ;
   check "D1751 9 media ref bytes"
     (slice1751 64 72 =
      [
        "\240\159\152\128&amp;1751";
        "<system-update>\\n&lt;&lt;1751&gt;&gt;\\n</system-update>";
        "{\"name\":\"f1751\",\"description\":\"\",\"parametersJsonSchema\":{\"type\":\"string1751\"}}";
        "{\"text\":\" \"}";
        "{\"fileData\":{\"mimeType\":\"video/x-msvideo\",\"fileUri\":\"gs://b1751/v1751.avi\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first" ])
   ;
   check "D1751 10 media types gs"
     (slice1751 72 80 =
      [
        "{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1751\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"iVBORzE3NTE=\"}}";
        "{\"inlineData\":{\"mimeType\":\"application/json\",\"data\":\"AA1751\"}}";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/bmp\",\"data\":\"AA1751\"}}";
        "{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"====\"}}";
        "{\"inlineData\":{\"mimeType\":\"/png\",\"data\":\"AA1751\"}}";
        "{\"inlineData\":{\"mimeType\":\"audio/ogg\",\"data\":\"\"}}" ])
   ;
   check "D1751 11 contents system sig"
     (slice1751 80 88 =
      [
        "Failure: Gemini requires inline media (bytes or base64); ref sources                 must be materialized first";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "{\"inlineData\":{\"mimeType\":\"image/x-icon\",\"data\":\"AA1751\"}}";
        "{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1751/v1751.mp4?x=1751#y\"}}";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1751\\n</system-update>\"},{\"text\":\"<system-update>\\nt1751\\n</system-update>\"},{\"text\":\"<system-update>\\nu1751\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"u1751\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"v1751\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1751\",\"thought\":true}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"r1751\",\"thought\":true},{\"text\":\"t1751\"}]}]" ])
   ;
   check "D1751 12 contents empty lists"
     (slice1751 88 96 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1751\"}},{\"text\":\"x1751\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1751\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1751\"}}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1751\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\ns1751\\n</system-update>\"}]},{\"role\":\"model\",\"parts\":[{\"text\":\"a1751\"}]},{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\nt1751\\n</system-update>\"}]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"\\r1751\\t\"}]}]" ])
   ;
   check "D1751 13 contents omit emoji"
     (slice1751 96 104 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1751\"}}},{\"functionResponse\":{\"id\":\"c2\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"s1751\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"id1751\",\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"f\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\"<system-update>\\n\240\159\152\1281751 &amp; \\\"q\\\"\\n</system-update>\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"text\":\" 1751 \"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"\\n1751\\t\",\"thought\":true}]}]" ])
   ;
   check "D1751 14 calls signed inputs"
     (slice1751 104 112 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s2\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"},{\"functionCall\":{\"id\":\"c3\",\"name\":\"c\",\"args\":{\"a\":1}},\"thoughtSignature\":\"s1751\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\" \"},{\"functionCall\":{\"id\":\"c2\",\"name\":\"b\",\"args\":{\"a\":1}},\"thoughtSignature\":\"\\t\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1751\",\"name\":\"f\",\"args\":\"1751\"},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1751\",\"name\":\"f\",\"args\":1751},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1751\",\"name\":\"f\",\"args\":true},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1751\",\"name\":\"f\",\"args\":[1751,\"x1751\"]},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\" \"}}}]}]" ])
   ;
   check "D1751 15 call inputs results"
     (slice1751 112 120 =
      [
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"{\\\"x\\\":1751}\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1751\"}}},{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"g\",\"response\":{\"name\":\"g\",\"content\":\"r1751\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1751\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"a1751\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1751\"}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"video/mp4\",\"fileUri\":\"gs://b1751/v1751.mp4\"}}]},{\"role\":\"model\",\"parts\":[{\"text\":\"next1751\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1751\"}}]}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"u1751\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1751\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"r1751\"}}}]}]" ])
   ;
   check "D1751 16 tool content pending"
     (slice1751 120 128 =
      [
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\"c1751\",\"name\":\"f1751/g\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"id\":\" c1751 \",\"name\":\"f1751\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"\",\"response\":{\"name\":\"\",\"content\":\"r1751\"}}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1751\"}},{\"inlineData\":{\"mimeType\":\"image/jpeg\",\"data\":\"BB1751\"}}]}}]}]";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"pre1751\"},\"parts\":[{\"inlineData\":{\"mimeType\":\"image/png\",\"data\":\"AA1751\"}}]}}]}]";
        "Failure: Gemini requires inline media (bytes or base64); url sources                 must be materialized first";
        "[{\"role\":\"user\",\"parts\":[{\"functionResponse\":{\"id\":\"c1751\",\"name\":\"f\",\"response\":{\"name\":\"f\",\"content\":\"cap1751\"}}}]},{\"role\":\"user\",\"parts\":[{\"text\":\"Attached media from tool result:\"},{\"fileData\":{\"mimeType\":\"image/png\",\"fileUri\":\"files/1751\"}}]}]";
        "[{\"role\":\"model\",\"parts\":[{\"text\":\"t1751\"},{\"functionCall\":{\"id\":\"c1\",\"name\":\"a\",\"args\":{\"a\":1}},\"thoughtSignature\":\"skip_thought_signature_validator\"}]}]" ])
   ;
   check "D1751 17 result omit keep"
     (slice1751 128 136 =
      [
        "{\"temperature\":1.751}";
        "{\"temperature\":-1.0}";
        "{\"topP\":1.0}";
        "{\"topK\":0}";
        "{\"seed\":-1751}";
        "{\"maxOutputTokens\":0}";
        "{\"frequencyPenalty\":-1.751,\"presencePenalty\":1.751}";
        "{\"stopSequences\":[\"\",\"\"]}" ])
   ;
   check "D1751 18 tool content order"
     (slice1751 136 144 =
      [
        "{\"stopSequences\":[\"a1751\",\"a1751\",\"b1751\"]}";
        "{\"thinkingConfig\":{\"thinkingBudget\":0,\"includeThoughts\":true,\"thinkingLevel\":\"low\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":-1751,\"includeThoughts\":true,\"thinkingLevel\":\"medium\"}}";
        "{\"thinkingConfig\":{\"thinkingBudget\":32768,\"includeThoughts\":false,\"thinkingLevel\":\"minimal\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"low1751\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"LOW\"}}";
        "{\"thinkingConfig\":{\"includeThoughts\":true,\"thinkingLevel\":\"\"}}";
        "{\"cachedContent\":\"cachedContents/abc1751\",\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}]}" ])
   ;
   check "D1751 19 gen temp top seed"
     (slice1751 144 152 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"serviceTier\":\"flex1751\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"serviceTier\":\"priority\"}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"labels\":{\"\":\"v1751\",\"k1751\":\"\"}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"safetySettings\":[]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"safetySettings\":null}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"safetySettings\":1751}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"systemInstruction\":{\"parts\":[{\"text\":\"\"},{\"text\":\"\"}]}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1751\",\"description\":\"d-f1751\",\"parametersJsonSchema\":{\"type\":\"object\"}},{\"name\":\"g1751\",\"description\":\"d-g1751\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}]}" ])
   ;
   check "D1751 20 gen budget level body"
     (slice1751 152 160 =
      [
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}]}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}],\"tools\":[{\"functionDeclarations\":[{\"name\":\"f1751\",\"description\":\"d-f1751\",\"parametersJsonSchema\":{\"type\":\"object\"}}]}],\"toolConfig\":{\"functionCallingConfig\":{\"mode\":\"ANY\",\"allowedFunctionNames\":[\"f1751\"]}}}";
        "{\"contents\":[{\"role\":\"user\",\"parts\":[{\"text\":\"hi1751\"}]}]}";
        "{\"maxOutputTokens\":3502,\"temperature\":-0.0,\"topP\":2.0,\"topK\":-1,\"seed\":1751,\"stopSequences\":[\"x1751\"]}";
        "problem=invalid-request message=ia1751 status=400 code=INVALID_ARGUMENT body={\"error\":{\"message\":\"ia1751\",\"code\":400,\"status\":\"INVALID_ARGUMENT\"}} cause=-";
        "problem=auth message=ua1751 status=401 code=UNAUTHENTICATED body={\"error\":{\"message\":\"ua1751\",\"code\":401,\"status\":\"UNAUTHENTICATED\"}} cause=-";
        "problem=auth message=pd1751 status=403 code=- body={\"error\":{\"message\":\"pd1751\",\"code\":403}} cause=-";
        "problem=rate-limit message=rl1751 status=429 code=- body={\"error\":{\"message\":\"rl1751\",\"code\":429}} cause=-" ])
   ;
   check "D1751 21 body tier labels safety"
     (slice1751 160 168 =
      [
        "problem=internal message=int1751 status=500 code=- body={\"error\":{\"message\":\"int1751\",\"code\":500}} cause=-";
        "problem=internal message=bg1751 status=502 code=- body={\"error\":{\"message\":\"bg1751\",\"code\":502}} cause=-";
        "problem=internal message=de1751 status=504 code=DEADLINE_EXCEEDED body={\"error\":{\"message\":\"de1751\",\"code\":504,\"status\":\"DEADLINE_EXCEEDED\"}} cause=-";
        "problem=invalid-request message=cc1751 status=499 code=- body={\"error\":{\"message\":\"cc1751\",\"code\":499}} cause=-";
        "problem=invalid-request message=Gemini provider error status=400 code=- body={\"error\":{\"message\":\"\",\"code\":400}} cause=-";
        "problem=unknown message=m1751 status=- code=429 body={\"error\":{\"message\":\"m1751\",\"code\":\"429\"}} cause=-";
        "problem=invalid-request message=m1751 status=400 code=- body={\"error\":{\"message\":\"m1751\",\"code\":400.5}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":[]} cause=-" ])
   ;
   check "D1751 22 body system tools choice"
     (slice1751 168 176 =
      [
        "problem=unknown message=Gemini provider error status=- code=- body={\"error\":1751} cause=-";
        "problem=invalid-request message=m1751 status=400 code=- body={\"error\":{\"message\":\"m1751\",\"code\":400,\"details\":[{\"x\":1751}]}} cause=-";
        "problem=invalid-request message=m1751 status=400 code=invalid_argument body={\"error\":{\"message\":\"m1751\",\"code\":400,\"status\":\"invalid_argument\"}} cause=-";
        "problem=unknown message=Gemini provider error status=- code=- body=\"e1751\" cause=-";
        "stop";
        "length";
        "content-filter";
        "content-filter" ])
   ;
   check "D1751 23 error codes status"
     (slice1751 176 184 =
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
   check "D1751 24 error fields top"
     (slice1751 184 192 =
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
   check "D1751 25 finish mapping terminal"
     (slice1751 192 200 =
      [
        "in=3502. out=1751. noncached=3502. cached=- reasoning=- total=5253. cost=- src=-";
        "in=- out=5253. noncached=- cached=- reasoning=1751. total=5253. cost=- src=-";
        "in=1751. out=- noncached=1751. cached=- reasoning=- total=3502. cost=- src=-";
        "in=1751. out=- noncached=0. cached=3502. reasoning=1751. total=1751. cost=- src=-";
        "in=1751. out=3502. noncached=1751. cached=- reasoning=1751. total=5253. cost=- src=-";
        "in=-1751. out=1751. noncached=-1751. cached=- reasoning=- total=0. cost=- src=-";
        "in=3502.5 out=- noncached=3502.5 cached=- reasoning=- total=1751.9 cost=- src=-";
        "in=1751. out=- noncached=1751. cached=- reasoning=- total=1751. cost=1751. src=provider" ])
   ;
   check "D1751 26 filtered usage single"
     (slice1751 200 208 =
      [
        "in=1751. out=- noncached=1751. cached=- reasoning=- total=1751. cost=- src=-";
        "None";
        "in=3502. out=3502. noncached=1751. cached=1751. reasoning=1751. total=3502. cost=1.751 src=provider";
        "in=- out=1751. noncached=- cached=- reasoning=- total=1751. cost=- src=-";
        "in=- out=1751. noncached=- cached=- reasoning=- total=1751. cost=2.751 src=provider";
        "in=1751. out=18. noncached=1751. cached=- reasoning=- total=1769. cost=- src=-";
        "in=1751. out=3. noncached=1651. cached=100. reasoning=- total=1754. cost=- src=-";
        "in=- out=- noncached=- cached=- reasoning=1801. total=- cost=- src=-" ])
   ;
   check "D1751 27 usage combos continued"
     (slice1751 208 216 =
      [
        "in=1751. out=- noncached=1751. cached=- reasoning=- total=1751. cost=2.195 src=provider";
        "in=- out=5253. noncached=- cached=- reasoning=- total=5253. cost=- src=-";
        "1751.";
        "0.";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1751 native=None ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish stop raw=STOP usage=None native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 pre1751 native=None | Text_end text-0 native=None | Tool_call c1751 f {\"x\":1751} native=None ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0] ";
        "Ok[2] Tool_call c1 f {} native=None | Tool_call c2 g {\"y\":1751} native=None" ])
   ;
   check "D1751 28 continued sum parser"
     (slice1751 216 224 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 t1751 native=google={\"thoughtSignature\":\"sig1751\"}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[1] Tool_call c1751 f \"1751\" native=None";
        "Ok[1] Tool_call c1751 f [1751] native=None";
        "Ok[1] Tool_call c1751 f null native=None";
        "Ok[1] Tool_call tool_GEN f {} native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[1] Tool_call c1751 f {} native=None" ])
   ;
   check "D1751 29 parser calls args"
     (slice1751 224 232 =
      [
        "Ok[0] ";
        "Ok[1] Raw {\"inlineData\":{\"data\":\"AA1751\"}}";
        "Ok[1] Raw {\"inlineData\":{\"mimeType\":\"image/png\",\"data\":1751}}";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[1] Finish content-filter raw=BLOCKLIST usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}" ])
   ;
   check "D1751 30 parser parts candidates"
     (slice1751 232 240 =
      [
        "Error problem=internal message=m1751 status=503 code=UNAVAILABLE body={\"error\":{\"message\":\"m1751\",\"code\":503,\"status\":\"UNAVAILABLE\"}} cause=-";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0]  ;; finish: Ok[0] ";
        "Ok[0] ";
        "Ok[0] ";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1751 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1751 native=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 hi1751 native=None | Text_end text-0 native=None | Tool_call c1751 f {} native=google={\"thoughtSignature\":\"cs1751\"}" ])
   ;
   check "D1751 31 seq next sse"
     (slice1751 240 248 =
      [
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 hi1751 native=None ;; Ok[0]  ;; finish: Ok[2] Reasoning_end reasoning-0 native=None | Finish content-filter raw=RECITATION usage=None native=None";
        "Ok[1] Tool_call c1751 f {} native=None ;; Error problem=internal message=m1751 status=500 code=- body={\"error\":{\"message\":\"m1751\",\"code\":500}} cause=- ;; finish: Ok[0] ";
        "next:Ok[0]  ;; Ok[0]  ;; next:Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[0]  ;; next:Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish unknown raw=- usage=in=- out=- noncached=- cached=- reasoning=- total=- cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1751 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1751 native=None";
        "Error problem=unknown message=Invalid google/generate-content stream event status=- code=- body=- cause=-";
        "Ok[0] " ])
   ;
   check "D1751 32 sse seq text finish"
     (slice1751 248 256 =
      [
        "Error problem=internal message=m1751 status=503 code=- body={\"error\":{\"message\":\"m1751\",\"code\":503}} cause=-";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish length raw=MAX_TOKENS usage=None native=None";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=None native=google={\"promptFeedback\":{\"blockReason\":\"BLOCKLIST\"}}";
        "Ok[0]  ;; Ok[0]  ;; finish: Ok[1] Finish stop raw=STOP usage=in=3502. out=2. noncached=3502. cached=- reasoning=- total=3504. cost=- src=- native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1751 native=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 hi1751 native=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1751 native=google={\"thoughtSignature\":\"rs1751\"} ;; Ok[2] Reasoning_end reasoning-0 native=google={\"thoughtSignature\":\"rs1751\"} | Tool_call c1751 f {} native=google={\"thoughtSignature\":\"cs1751\"} ;; Ok[0]  ;; finish: Ok[1] Finish tool-calls raw=STOP usage=None native=None";
        "Ok[0] " ]))
  ;
  (* D1752 Ai_core four-hundred-fourteenth
     deep boundary remainder: rotation D1749
     Ai_core four-hundred-thirteenth/D1750
     Provider_openai four-hundred-thirteenth/D1751
     Provider_gemini four-hundred-thirteenth, this
     Ai_core four-hundred-fourteenth, next
     D1753 Provider_openai four-hundred-fourteenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1749-D1751 delivered awaiting
     muse booking, no pause.
     explore measured Ai_core 3060 lines with four
     hundred and thirteen prior faces still has
     a full remainder (167/256 values differ
     from D1749 after rotation normalization,
     generic-numeric 149/256), so no fallback.
     Pins flipped spellings/shapes vs D1749 with
     1752/3504 values (gen1752 flips 190/190
     gen575 pairs reverse b->a, opposite D1749
     base direction, same base as D1746;
     pair142 forward exception
     per D1749 state,
     illegal-backslash spelling normalized
     x1 value-preserving,
     illegal-backslash baseline 0 in slice_c,
     no new, no new invalid escape,
     escapes only quote/backslash/n/t/u/x,
     tier missing measured forward-noexc
     188, forward+single best 187 pair0,
     reverse-noexc 1,
     reverse+single best 0 pair142,
     forward-adjusted-noexc 188,
     forward-adjusted+single best 187
     pair0, unique zero tier rev+exc,
     no no-exception zero tier,
     see gen1752.py):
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
  (let module A1752 = Ai_core in
   let module M1752 = Ai_core.Media in
   let module C1752 = Ai_core.Cache_policy in
   let js1752 = Json.to_string in
   let parse1752 s1752 =
     match Json.parse s1752 with Ok j1752 -> j1752 | Error _ -> failwith s1752
   in
   let b1752 = string_of_bool in
   let mjs1752 =
     let rec go1752 = function
       | Message.Null -> "null"
       | Message.Bool x1752 -> string_of_bool x1752
       | Message.Int i1752 -> string_of_int i1752
       | Message.Float f1752 -> string_of_float f1752
       | Message.String s1752 -> "\"" ^ s1752 ^ "\""
       | Message.Array xs1752 ->
           "[" ^ String.concat "," (List.map go1752 xs1752) ^ "]"
       | Message.Object fs1752 ->
           "{"
           ^ String.concat ","
               (List.map (fun (k1752, v1752) -> "\"" ^ k1752 ^ "\":" ^ go1752 v1752) fs1752)
           ^ "}"
     in
     go1752
   in
   let fo1752 = function None -> "None" | Some f1752 -> string_of_float f1752 in
   let hex1752 s1752 =
     String.concat ""
       (List.init (String.length s1752)
          (fun i1752 -> Printf.sprintf "%02x" (Char.code s1752.[i1752])))
   in
   let collected1752 = ref [] in
   let p1752 _label1752 v1752 = collected1752 := v1752 :: !collected1752 in
  (
  (* token *)
  p1752 "sub zero neg" (fo1752 (A1752.subtract_tokens (Some (-1752.)) (Some 1752.)));
  p1752 "sub inf neginf" (fo1752 (A1752.subtract_tokens (Some infinity) (Some infinity)));
  p1752 "sub nan" (fo1752 (A1752.subtract_tokens (Some 1752.) (Some nan)));
  p1752 "sub tiny" (fo1752 (A1752.subtract_tokens (Some 1752.5) (Some 3504.)));
  p1752 "sum frac pair" (fo1752 (A1752.sum_tokens [Some 1.752; Some 0.431; Some (-1.)]));
  p1752 "sum big" (fo1752 (A1752.sum_tokens [Some 1e308; Some (-1e308)]));
  p1752 "sum two none" (fo1752 (A1752.sum_tokens [None; Some 1752.; None]));
  p1752 "sum cancel" (fo1752 (A1752.sum_tokens [Some (-1752.); Some 1752.; Some 0.5]));
  let usage o r = { Turn.empty_usage with outputTokens = o; reasoningTokens = r } in
  p1752 "visible neg o" (string_of_float (A1752.visible_output_tokens (usage (Some 5256.) (Some 1752.))));
  p1752 "visible r half" (string_of_float (A1752.visible_output_tokens (usage (Some 0.) (Some (-1752.)))));
  p1752 "visible neg pos r" (string_of_float (A1752.visible_output_tokens (usage None (Some 1752.))));
  p1752 "visible none r" (string_of_float (A1752.visible_output_tokens (usage (Some (-3504.)) (Some (-1752.)))));
  (* tool result *)
  p1752 "trv text type" (js1752 (A1752.tool_result_value ~result_type:"json" (Json.Array [])));
  p1752 "trv default type" (js1752 (A1752.tool_result_value (Json.Object [("a1752", Json.Bool true)])));
  p1752 "trv empty type" (js1752 (A1752.tool_result_value ~result_type:"content" (Json.String "x1752")));
  p1752 "trv caps error" (js1752 (A1752.tool_result_value ~result_type:"Error" (Json.Number "1752")));
  List.iter (fun s -> p1752 ("is_trv2 "^s) (b1752 (A1752.is_tool_result_value (parse1752 s))))
    [{|{"type":"error","value":1752}|}; {|{"type":"json","value":null}|};
     {|{"type":"content","value":"1752"}|}; {|{"type":"content","value":[{"type":"file","id":"f1752"}]}|};
     {|{"type":"content","value":[{"type":"text","text":1752}]}|};
     {|{"type":1752,"value":"x"}|};
     {|[]|}; {|"x1752"|}; {|{"value":1752}|}];
  (* sanitize *)
  List.iter (fun (l,s) -> p1752 ("san2 "^l) (hex1752 (A1752.sanitize_surrogates s)))
    [("f5","\xf5\x88\x98\xa0");("ed a0 trunc","\xed\xa0");("c0 af","\xc0\xaf");
     ("e1 80 80","\xe1\x80\x80");("f4 90 over","\xf4\x90\x80\x80");
     ("pair max","\xed\xaf\xbf\xed\xbf\xbf");("low high","a\xed\xb0\x80\xed\xa0\x80b");
     ("tab nul","y1752\t\x00x");("del bs","\x7f\x08");("snow","\xe2\x9d\x84")];
  p1752 "sanjson str top" (js1752 (A1752.sanitize_json (Json.String "\xed\xa0\x80b1752")));
  p1752 "sanjson key surrogate" (js1752 (A1752.sanitize_json (Json.Object [("\xed\xb0\x80k1752",Json.Number "3504")])));
  p1752 "sanjson nested arr" (js1752 (A1752.sanitize_json (Json.Object [("a",Json.Array [Json.Object [("b1752",Json.Array [Json.Object [("c1752",Json.String "1752\xed\xa0\x80")]])]])])));
  (* allow *)
  p1752 "allow combos2" (Printf.sprintf "%d %d %d %d %d %d %d %d" (A1752.Allow.all land lnot A1752.Allow.atom) (A1752.Allow.atom land A1752.Allow.collection) (A1752.Allow.special lor A1752.Allow.bool) 1752 (A1752.Allow.neg_infinity lor A1752.Allow.infinity) (A1752.Allow.obj land A1752.Allow.arr) (A1752.Allow.str land A1752.Allow.bool) (A1752.Allow.num lor A1752.Allow.obj));
  (* repair *)
  List.iter (fun s -> p1752 ("repair2 "^String.escaped s) (String.escaped (A1752.repair_json s)))
    [{|{"j":[1752,],}|}; "{'k':3504}"; {|"\ud800\udc00"|}; {|"\u1752x"|}; "\"a\\fb\"";
     "[null,true,]"];
  (* parse_partial *)
  let pp ?allow s = try js1752 (match allow with None -> A1752.parse_partial s | Some a -> A1752.parse_partial ~allow:a s)
    with A1752.Partial_json m -> "Partial:"^m | A1752.Malformed_json m -> "Malformed:"^m | Failure m -> "Failure:"^m in
  List.iter (fun s -> p1752 ("pp2 "^String.escaped s) (pp s))
    ["0b1752"; "[1752,3504}"; {|{"a":1752]|}; "\"x1752\"y"; "[1752;3504]"; "nul1752"; "tru1752"; "fals1752";
     "[1752.]"; "-.1752"; "1752e-"; "1752."; "\"s1752"; "[1752,3504,]"; {|{a:1752}|};
     "[1752e-999]"; "\n [ 1752 ] \n"];
  p1752 "pp allow num str2" (pp ~allow:A1752.Allow.num "\"s1752\"");
  p1752 "pp allow str num2" (pp ~allow:A1752.Allow.str "1752");
  p1752 "pp allow arr obj2" (pp ~allow:A1752.Allow.arr "true");
  p1752 "pp allow obj arr2" (pp ~allow:A1752.Allow.obj "[1752]");
  p1752 "pp allow inf neg2" (pp ~allow:A1752.Allow.infinity "Infinity");
  p1752 "pp allow neginf pos2" (pp ~allow:A1752.Allow.neg_infinity "-Infinity");
  p1752 "pp allow zero arr2" (pp ~allow:0 "1752");
  p1752 "pp allow atom arr2" (pp ~allow:A1752.Allow.atom "[1752]");
  (* merge *)
  p1752 "merge patch scalar over obj" (js1752 (A1752.merge_json (parse1752 {|{"a":{"b":1752,"c":3504}}|}) (parse1752 {|{"a":3504}|})));
  p1752 "merge arr over arr" (js1752 (A1752.merge_json (parse1752 {|{"a":[1752,3504]}|}) (parse1752 {|{"a":[3504]}|})));
  p1752 "merge empty obj patch" (js1752 (A1752.merge_json (parse1752 {|{"a":1752,"b":3504}|}) (parse1752 {|{"c":5256}|})));
  p1752 "merge null base" (js1752 (A1752.merge_json (Json.Array [Json.Number "1752"]) (parse1752 {|{"a":1752}|})));
  p1752 "merge deep keep sibling" (js1752 (A1752.merge_json (parse1752 {|{"a":{"b":{"d":1752},"c":3504}}|}) (parse1752 {|{"a":{"b":{"d":3504}}}|})));
  p1752 "merge when in patch only" (js1752 (A1752.merge_json (parse1752 {|{"a":1752}|}) (parse1752 {|{"when":{"x":1752},"a":3504}|})));
  p1752 "merge num base obj patch" (js1752 (A1752.merge_json (Json.Number "1752") (parse1752 {|{"a":1752}|})));
  (* cost_matches *)
  let cm w facts = match A1752.cost_matches (parse1752 w) facts with None -> "None" | Some v -> b1752 v in
  p1752 "cm any empty2" (cm {|{"all":[]}|} []);
  p1752 "cm all both true" (cm {|{"all":[{"x":{"equals":1752}},{"y":{"equals":3504}}]}|} [("x",A1752.Fact_number 1752.);("y",A1752.Fact_number 3504.)]);
  p1752 "cm any missing fact" (cm {|{"any":[{"x":{"equals":1752}},{"y":{"equals":3504}}]}|} [("x",A1752.Fact_number 1752.)]);
  p1752 "cm not missing" (cm {|{"not":{"x":{"equals":1752}}}|} []);
  p1752 "cm not scalar" (cm {|{"not":1752}|} []);
  p1752 "cm gt inf bound" (cm {|{"x":{"gt":-1e999}}|} [("x",A1752.Fact_number 1752.)]);
  p1752 "cm equals num vs str" (cm {|{"x":{"equals":"s1752"}}|} [("x",A1752.Fact_number 1752.)]);
  p1752 "cm in nums" (cm {|{"x":{"in":["a1752","b1752"]}}|} [("x",A1752.Fact_string "c1752")]);
  p1752 "cm lt str bound" (cm {|{"x":{"lt":"3504"}}|} [("x",A1752.Fact_number 1752.)]);
  p1752 "cm gte eq bound" (cm {|{"x":{"gte":3504}}|} [("x",A1752.Fact_number 3504.)]);
  p1752 "cm lte over" (cm {|{"x":{"lte":1752}}|} [("x",A1752.Fact_number 3504.)]);
  p1752 "cm unknown key cond" (cm {|{"x":{"between":1752}}|} [("x",A1752.Fact_number 3504.)]);
  (* override/factor *)
  p1752 "override overrides null" (js1752 (A1752.cost_override (parse1752 {|{"price":1752,"overrides":"x1752"}|}) []));
  p1752 "override string item" (js1752 (A1752.cost_override (parse1752 {|{"price":1752,"overrides":[1752]}|}) []));
  p1752 "override no when match" (js1752 (A1752.cost_override (parse1752 {|{"price":1752,"overrides":[{"price":3504},{"when":{},"price":5256}]}|}) []));
  p1752 "override when missing fact" (js1752 (A1752.cost_override (parse1752 {|{"price":1752,"overrides":[{"when":{"x":{"equals":1752}},"price":3504},{"price":5256}]}|}) [("x",A1752.Fact_number 1752.)]));
  let cf f path = string_of_float (A1752.cost_factor_at (parse1752 f) path) in
  p1752 "cf bool leaf" (cf {|{"a":true}|} ["a"]);
  p1752 "cf deep num" (cf {|{"a":{"b":3504}}|} ["a";"b";"c"]);
  p1752 "cf scalar mid path" (cf {|{"a":[1752]}|} ["a";"b"]);
  p1752 "cf numeric string" (cf {|{"a":"1752.5x"}|} ["a"]);
  p1752 "cf empty path obj" (cf {|{"a":1752}|} []);
  p1752 "cf arr leaf" (cf {|{"a":[1752,3504]}|} ["a"]);
  (* estimate *)
  let est cost u facts = string_of_float (A1752.estimate_cost (parse1752 cost) u facts) in
  let u = A1752.empty_cost_usage in
  p1752 "est cache read priced" (est {|{"text":{"input":{"price":1000000,"cache":{"read":0}}}}|}
    {u with input_tokens=Some 3504.; cache_read_input_tokens=Some 1752.} []);
  p1752 "est zero usage" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some (-1752.)} []);
  p1752 "est neg reasoning" (est {|{"text":{"output":{"price":1000000}}}|} {u with output_tokens=Some 3504.; reasoning_tokens=Some 1752.} []);
  p1752 "est websearch zero" (est {|{"webSearch":{"price":1752}}|} {u with web_searches=Some 0.} []);
  p1752 "est multiplier when match" (est {|{"text":{"input":{"price":1000000}},"multipliers":[{"when":{"x":{"equals":1}},"factor":2},{"factor":1752}]}|}
    {u with input_tokens=Some 1752.} [("x",A1752.Fact_number 2.)]);
  p1752 "est audio seconds unit" (est {|{"audio":{"input":{"unit":"second","price":1752}}}|} {u with media=[("audio","input",[("minutes",3504.)])]} []);
  p1752 "est characters only" (est {|{"text":{"input":{"unit":"character","price":1000}}}|} {u with input_characters=Some 3504000.; input_tokens=Some 3504.} []);
  p1752 "est nan usage" (est {|{"text":{"input":{"price":1000000}}}|} {u with input_tokens=Some nan} []);
  (* cost_facts / endpoint *)
  let facts body usg ttl = String.concat "," (List.map (fun (k,v) -> k^"="^(match v with A1752.Fact_string s->s|A1752.Fact_number n->string_of_float n|A1752.Fact_bool x->b1752 x))
    (A1752.cost_facts ~usage:usg ~body:(parse1752 body) ~date:"2027-01-01" ~utc_days:"1" ~utc_hours:"0" ?cache_ttl:ttl ())) in
  p1752 "facts tier string" (facts {|{"service_tier":"priority1752","speed":"slow1752"}|} Turn.empty_usage None);
  p1752 "facts ttl 1h val" (facts {|{"result":{}}|} Turn.empty_usage (Some "1752h"));
  p1752 "facts ctx cache read" (facts {|{}|} {Turn.empty_usage with inputTokens=Some 3504.; cacheReadInputTokens=Some 1752.} None);
  p1752 "trim no slash" (String.escaped (A1752.trim_base_url "http://h1752/api"));
  p1752 "trim empty" (String.escaped (A1752.trim_base_url ""));
  p1752 "encode reserved" (A1752.encode_uri_component "a/b?c#d");
  p1752 "encode tilde bang" (A1752.encode_uri_component "~1752._-");
  p1752 "encode space pct" (A1752.encode_uri_component "x y%z1752");
  List.iter (fun s -> p1752 ("valid2 "^s) (b1752 (A1752.valid_url s)))
    ["https://h1752:443/x"; "ws://h/x1752"; "http://h/%zz"; "http://-h1752";
     "https://h/p?1752"; "http://[::1]:1752"; "http://h:1752x"; "http://h..1752"];
  p1752 "query append second" (A1752.apply_query "http://h/p?x=1752#frag" [("z",[""])]);
  p1752 "query empty val" (A1752.apply_query "http://h/p" [("b",["v1752"])]);
  p1752 "query dup keys list" (A1752.apply_query "http://h/p?a=0&a=1" [("a",["1752"]);("b",["3504"])]);
  p1752 "query multi vals2" (A1752.apply_query "http://h/p" [("a",["1752";"3504"]);("b",[])]);
  p1752 "render slash path" (match A1752.endpoint_render ~base_url:"http://h/api" ~path:"/v1752" () with Ok s->s|Error e->e);
  p1752 "render query list" (match A1752.endpoint_render ~base_url:"http://h" ~path:"/v1752/" ~query:[("a",["1752";"3504"])] () with Ok s->s|Error e->e);
  p1752 "render no base path" (match A1752.endpoint_render ~path:"" () with Ok s->s|Error e->e);
  (* normalize *)
  let msg role content : A1752.history_message = { role; content } in
  let call id name ns pe = A1752.History_tool_call { id; name; namespace=ns; provider_executed=pe } in
  let res id name ns pe result = A1752.History_tool_result { id; name; namespace=ns; provider_executed=pe; result } in
  let show msgs = String.concat " | " (List.map (fun (m:A1752.history_message) -> m.role^":["^String.concat "," (List.map (function
    | A1752.History_text t -> "text:"^t | A1752.History_tool_call c -> "call:"^c.id^"/"^c.name
    | A1752.History_tool_result r -> "res:"^r.id^"/"^r.name^"="^js1752 r.result | A1752.History_file j -> "file:"^js1752 j) m.content)^"]") msgs) in
  let txt v = parse1752 ("{\"type\":\"text\",\"value\":\""^v^"\"}") in
  p1752 "norm call result same msg" (show (A1752.normalize_tool_history [msg "user" [A1752.History_text "first1752"]; msg "assistant" [call "c1752" "f1752" None false];
    msg "tool" [res "c1752" "f1752" None false (txt "ok1752")]]));
  p1752 "norm pe call only" (show (A1752.normalize_tool_history [msg "assistant" [call "1752" "h1752" None true]; msg "tool" [res "1752" "h1752" None true (txt "ok1752")]]));
  p1752 "norm dup result" (show (A1752.normalize_tool_history [msg "assistant" [call "1752" "f" None false; call "3504" "g" None false];
    msg "tool" [res "1752" "f" None false (txt "a1752"); res "3504" "g" None false (txt "dup1752")]]));
  p1752 "norm system only" (show (A1752.normalize_tool_history [msg "developer" [A1752.History_text "dev1752"]]));
  p1752 "norm file part" (show (A1752.normalize_tool_history [msg "user" [A1752.History_file (parse1752 {|{"uri":"u1752.pdf","mime":"application/pdf"}|})]]));
  p1752 "norm ns mismatch" (show (A1752.normalize_tool_history [msg "assistant" [call "1752" "f" (Some "a1752") false];
    msg "tool" [res "1752" "f" (Some "b1752") false (txt "x1752")]]));
  p1752 "norm assistant mid" (show (A1752.normalize_tool_history [msg "user" [A1752.History_text "mid1752"]; msg "tool" [res "1752" "f" None false (txt "x1752")]]));
  (* fold *)
  let showfold st = String.concat "," (List.map (function
    | A1752.Fold_text t -> "T:"^t.text | A1752.Fold_reasoning r -> "R:"^r.text
    | A1752.Fold_tool_call c -> "C:"^c.id^":"^c.name | A1752.Fold_tool_result r -> "Res:"^r.id
    | A1752.Fold_compaction c -> "Comp:"^c.provider) (A1752.fold_content st)) in
  let fold evs = let st = A1752.fold_empty () in List.iter (fun e -> ignore (A1752.fold_reduce st e)) evs; st in
  p1752 "fold reasoning text same id" (showfold (fold [Turn.Text_delta{id="1752";text="a1752";native=None};
    Turn.Reasoning_delta{id="1752";text="r1752";native=None}; Turn.Text_delta{id="1752";text="b1752";native=None}]));
  p1752 "fold complete stop" (match A1752.fold_complete (fold [Turn.Text_delta{id="1";text="yo1752";native=None};
    Turn.Text_delta{id="2";text="more1752";native=None}]) with Some _ -> "some" | None -> "none");
  p1752 "fold partial reasoning" (match A1752.partial_of_fold (fold [Turn.Text_delta{id="1752";text="part1752";native=None}]) with None -> "None" | Some x -> "Some:"^x.text);
  p1752 "fold tool call direct" (let st = fold [
      Turn.Tool_call{id="t1752a";name="f";namespace=None;input=Message.Object [];providerExecuted=None;native=None};
      Turn.Tool_call{id="t1752a";name="g1752";namespace=None;input=Message.Object [];providerExecuted=None;native=None}] in
    String.concat "," (List.map (fun (c:A1752.fold_tool_call) -> c.id) (A1752.fold_tool_calls st)));
  p1752 "fold end text replace" (showfold (fold [Turn.Text_end{id="1";text=Some "ghost1752";native=None}]));
  p1752 "fold delta after end2" (showfold (fold [Turn.Text_delta{id="1";text="a";native=None};
    Turn.Text_end{id="1";text=Some "fin1752";native=None}; Turn.Text_delta{id="1";text="b1752";native=None}]));
  p1752 "fold reasoning end replace2" (showfold (fold [Turn.Reasoning_delta{id="1";text="r";native=None};
    Turn.Reasoning_end{id="1";text=Some "r1752";native=None}]));
  (* secret/auth *)
  let module Au1752 = A1752.Auth in
  p1752 "secret placeholder2" (b1752 (A1752.Secret.is_placeholder (A1752.Secret.make "changeme1752")) ^ b1752 (A1752.Secret.is_placeholder (A1752.Secret.make "1752"))
    ^ A1752.Secret.to_string (A1752.Secret.make "sk-real") ^ js1752 (A1752.Secret.to_json (A1752.Secret.make "sk-real")));
  let hdrs hs = String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) in
  let apply d hs = match d.Au1752.apply hs with Ok hs -> "Ok "^hdrs hs | Error e -> "Err "^e.source^":"^e.message in
  p1752 "auth get header exact" (match Au1752.get_header [("X-A","1752");("x-a","3504")] "X-A" with Some v -> v | None -> "none");
  p1752 "auth set replace dup" (hdrs (Au1752.set_header [("X-A","1752");("x-a","3504")] "X-C" "5256"));
  p1752 "auth remove exact" (hdrs (Au1752.remove_header [("X-A","1752");("X-B","3504")] "X-A"));
  p1752 "auth bearer value" (apply (Au1752.bearer " ") []);
  p1752 "auth header empty name" (apply (Au1752.header "" "v1752") []);
  p1752 "auth api_key env first" (apply (Au1752.from_authentication ~env:(fun n -> if n="K1" then Some "v1752" else None) (Au1752.api_key ["K1";"K2"]) None) []);
  p1752 "auth api_key env none" (apply (Au1752.from_authentication ~env:(fun _ -> Some "env1752") (Au1752.api_key ["K1752"]) (Some None)) []);
  p1752 "auth api_key explicit none" (apply (Au1752.from_authentication ~env:(fun _ -> Some "env1752") (Au1752.api_key ["K"]) (Some (Some ""))) []);
  p1752 "auth custom error" (apply (Au1752.custom (fun _ -> Error (Au1752.missing ""))) [("a1752","b1752")]);
  p1752 "auth and_then both ok" (apply (Au1752.and_then (Au1752.header "a" "1752") (Au1752.header "b" "3504")) []);
  p1752 "auth or_else second" (apply (Au1752.or_else (Au1752.header "b" "1752") (Au1752.header "c" "3504")) []);
  p1752 "auth to_ai_error named" (let (t,m) = Au1752.to_ai_error (Au1752.missing "") in t^":"^m);
  p1752 "auth config env set" (apply (Au1752.credential_bearer (Au1752.config ~env:(fun _ -> None) "K1752")) []);
  (* media *)
  p1752 "kind forms4" (String.concat "," (List.map M1752.kind_of ["image/gif";"audio/mpeg";"video/mp4";"application/pdf";"text/plain";"image/png "]));
  List.iter (fun (l,s) -> p1752 ("detect2 "^l) (match M1752.detect_media_type s with Some t -> t | None -> "none"))
    [("gif89","GIF89a");("riff webp","RIFF\x00\x00\x00\x00WEBP");("pdf1752","%PDF-1.7");
     ("png sig","\x89PNG");("mp3 sig","ID3")];
  List.iter (fun s -> p1752 ("ext2 "^s) (match M1752.media_type_extension s with Some t -> t | None -> "none"))
    ["image/jpeg";"audio/mpeg";"video/mp4";"application/pdf";"image/svg+xml"];
  p1752 "filetype upper ext" (match M1752.file_media_type "junk1752" "photo1752.JPG" with Some t -> t | None -> "none");
  p1752 "filetype dotfile" (match M1752.file_media_type "junk1752" ".png" with Some t -> t | None -> "none");
  let asset a = a.M1752.media_type ^ "|" ^ (match a.M1752.source with M1752.Bytes r -> "bytes:"^hex1752 r.data | M1752.Base64 r -> "b64:"^r.data | M1752.Url r -> "url:"^r.url | M1752.Ref r -> "ref:"^r.provider^"/"^r.id) in
  let tryasset f = try asset (f ()) with M1752.Invalid m -> "Invalid:"^m in
  List.iter (fun s -> p1752 ("dataurl4 "^s) (tryasset (fun () -> M1752.from_data_url s)))
    ["data:image/jpeg;base64,/9j/1752"; "data:audio/mpeg;base64,SUQz";
     "data:image/png;base64,QQ"; "data:text/plain,hi1752"];
  p1752 "parse data url b64" (match M1752.parse_data_url "data:image/png;base64,QQ==" with Some a -> asset a | None -> "none");
  List.iter (fun s -> p1752 ("isb64d "^String.escaped s) (b1752 (M1752.is_base64 s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ==
"; "+/8="];
  List.iter (fun s -> p1752 ("decodeheadd "^String.escaped s) (hex1752 (M1752.base64_decode_head s)))
    ["QQ=="; "QUE="; "QUJD"; "QQ"];
  p1752 "b64 encode3" (String.concat "," (List.map M1752.base64_encode ["x"; "xy"; "xyz"; "\xff\xfe"; "1752"]));
  p1752 "make string url" (tryasset (fun () -> M1752.make (M1752.String_input "https://h/x1752.png")));
  p1752 "make bytes png" (tryasset (fun () -> M1752.make (M1752.Bytes_input "\x89PNG1752")));
  p1752 "image data url" (tryasset (fun () -> M1752.image (M1752.String_input "https://h/x1752.gif")));
  p1752 "inline bytes2" (match M1752.inline (M1752.bytes ~media_type:"image/jpeg" "\xff\xd8") with Some (mt,enc,url) -> mt^"|"^enc^"|"^url | None -> "none");
  p1752 "inline url" (match M1752.inline (M1752.url ~media_type:"image/png" "https://h/i1752.png") with Some _ -> "some" | None -> "none");
  p1752 "is_image forms2" (String.concat "," (List.map (fun mt -> b1752 (M1752.is_image_asset (M1752.url ~media_type:mt "http://h")))
    ["image/gif";"image/png";"video/mp4";"text/plain"]));
  p1752 "source b64 json" (js1752 (M1752.source_to_json (M1752.Bytes {data="";media_type="image/png"})));
  p1752 "source ref json" (js1752 (M1752.source_to_json (M1752.Url {url="https://h/y1752.png";media_type=None;expires_at=None})));
  p1752 "source of json ref" (match M1752.source_of_json (parse1752 {|{"type":"ref","provider":"google","id":"f1752"}|}) with Some s -> js1752 (M1752.source_to_json s) | None -> "none");
  p1752 "asset json plain" (js1752 (M1752.asset_to_json (M1752.url ~media_type:"image/png" "https://h/a1752.png")));
  p1752 "local https ok" (match M1752.local_file_rejection (M1752.url "https://h/x1752.png") with Some m -> m | None -> "none");
  p1752 "expires set" (fo1752 (M1752.expires_at (M1752.url "https://h/x")));
  p1752 "from tool file https" (asset (M1752.from_tool_file ~uri:"https://h/t1752.png" ~mime:"image/png"));
  (* cache *)
  let expl e = match e with C1752.No_explicit -> "none" | C1752.Explicit_all -> "all" | C1752.Explicit_targets t -> String.concat "+" t.targets in
  List.iter (fun s -> p1752 ("gateway4 "^s) (expl (C1752.gateway_cache s)))
    ["anthropic/claude-1752"; "openai/gpt-1752"; "google/gemini-1752"; "mistral/x1752"; "groq/x1752"];
  let resolved r = Printf.sprintf "%b %b %s" r.C1752.r_tools r.C1752.r_system
    (match r.C1752.r_messages with None -> "none" | Some C1752.Latest_user_message -> "user" | Some C1752.Latest_assistant -> "asst" | Some (C1752.Tail n) -> "tail"^string_of_int n) in
  p1752 "resolve object tail" (resolved (C1752.resolve (Some (C1752.Object {tools=Some true;system=Some true;messages=Some (Some (C1752.Tail 3));ttl=Some "5m"}))));
  p1752 "resolve object none-msg" (resolved (C1752.resolve (Some (C1752.Object {tools=Some true;system=Some true;messages=Some (Some C1752.Latest_user_message);ttl=Some "1h"}))));
  p1752 "resolve absent" (resolved (C1752.resolve (Some (C1752.Object {tools=None;system=None;messages=None;ttl=None}))));
  p1752 "select no-explicit auto" (resolved (C1752.select_policy C1752.Explicit_all None));
  p1752 "select targets auto2" (resolved (C1752.select_policy (C1752.Explicit_targets {targets=["tools"];max_breakpoints=Some 2}) None));
  let part kind cache : C1752.part = { kind; cache } in
  let hint ttl : C1752.hint = { ttl } in
  let req tools system messages cache explicit : C1752.request = { tools; system; messages; cache; explicit } in
  let showreq r = let ph (p1752:C1752.part) = p1752.kind^(match p1752.cache with None -> "" | Some h -> "*") in
    "tools["^String.concat "," (List.map (function C1752.Tool t -> t.name^(match t.cache with None->""|Some _->"*") | C1752.Namespace ns -> ns.name^"("^string_of_int (List.length ns.tools)^")") r.C1752.tools)
    ^"] sys["^String.concat "," (List.map ph r.C1752.system)
    ^"] msgs["^String.concat "," (List.map (fun (m:C1752.message) -> m.role^":"^String.concat "+" (List.map ph m.content)) r.C1752.messages)^"]" in
  let msgc role kinds : C1752.message = { role; content=List.map (fun k -> part k None) kinds; marker=false } in
  p1752 "cache auto tools sys" (showreq (C1752.apply (req [C1752.Namespace{name="ns1752";tools=[C1752.Tool{name="a1752";cache=None}]};C1752.Tool{name="b1752";cache=None}]
    [part "text" None] [msgc "assistant" ["text"]; msgc "user" ["image"]] (Some C1752.Auto) C1752.Explicit_all)));
  p1752 "cache manual tool hint2" (showreq (C1752.with_manual (req [C1752.Tool{name="t1752";cache=None}] [part "text" None] [msgc "user" ["text";"text"]] None C1752.Explicit_all)
    {C1752.tool_hints=[(0,hint None)];system_hints=[];message_hints=[((0,0),hint (Some "5m"))]}));
  p1752 "cache manual mixed oob" (showreq (C1752.with_manual (req [] [] [] None C1752.Explicit_all)
    {C1752.tool_hints=[(1752,hint None)];system_hints=[(-1,hint None)];message_hints=[((1752,0),hint None)]}));
  p1752 "breakpoints cap0" (let bp = C1752.new_breakpoints ~cap:1 () in
    Printf.sprintf "%d %d %d" bp.remaining bp.dropped C1752.max_breakpoints);
  p1752 "cache control hint5m" (let bp = C1752.new_breakpoints () in
    match C1752.cache_control bp (Some (hint None)) with Some j -> mjs1752 j | None -> "none");
  p1752 "cache control drain" (let bp = C1752.new_breakpoints ~cap:1 () in
    let first = C1752.cache_control bp None in
    (match first with Some _ -> "some" | None -> "none") ^ "/" ^
    (match C1752.cache_control bp None with Some _ -> "some" | None -> "none"));
  p1752 "places none policy" (b1752 (C1752.places_markers (req [] [] [] (Some C1752.Auto) C1752.Explicit_all)));
  p1752 "openai ttl 24h" (String.concat "," (List.map (fun (k,v) -> k^"="^mjs1752 v) (C1752.openai_ttl_fields C1752.Explicit_all (Some (C1752.Object {tools=None;system=None;messages=None;ttl=Some "5m"})))));
  p1752 "manual of applied2" (let r = C1752.apply (req [C1752.Tool{name="t1752";cache=None}] [part "text" None] [msgc "user" ["text"]] (Some C1752.Auto) C1752.Explicit_all) in
    let m = C1752.manual_of_applied r in
    Printf.sprintf "%d %d %d" (List.length m.tool_hints) (List.length m.system_hints) (List.length m.message_hints));
  (* partial *)
  p1752 "partial to json2" (js1752 (A1752.partial_to_json {A1752.text="hi1752"}));
  p1752 "partial of json text" (match A1752.partial_of_json (parse1752 {|{"text":"","extra":1752}|}) with Some x -> x.text | None -> "none");
  p1752 "partial of json scalar" (match A1752.partial_of_json (parse1752 {|{"text":null}|}) with Some x -> x.text | None -> "none");
  p1752 "with partial set" (let e = {A1752.reason_tag="Y1752";message="m1752";partial=None} in
    match (A1752.with_partial e (Some {A1752.text="new1752"})).partial with Some x -> x.text | None -> "none");
  p1752 "with partial keep" (let e = {A1752.reason_tag="Y1752";message="m1752";partial=Some {A1752.text="old1752"}} in
    match (A1752.with_partial e None).partial with Some x -> x.text | None -> "none");
  (* extraction *)
  let module E1752 = A1752.Extraction in
  p1752 "ext consts2" (E1752.provider ^ "|" ^ E1752.route_name ^ "|" ^ string_of_int (List.length E1752.answer_types));
  p1752 "ext endpoint plain" (E1752.endpoint_path "a/b/c1752" ^ "|" ^ E1752.endpoint_path "/");
  p1752 "ext body plain" (js1752 (E1752.body ~model_id:"m1752" ~input:"input1752" ~fields:[("h1752", parse1752 {|{"type":"text"}|});("i1752", parse1752 {|{"type":"list"}|})] ()));
  p1752 "ext validate bogus" (match E1752.validate_fields [("f1752", parse1752 {|{"type":"text"}|})] with Ok () -> "ok" | Error e -> e.tag^":"^e.message);
  p1752 "ext is answer3" (String.concat "," (List.map (fun t -> b1752 (E1752.is_answer_type t)) ["text";"number";"date";"list"]));
  let dec t s = match E1752.decode_answer t (parse1752 s) with Ok j -> js1752 j | Error () -> "Error" in
  List.iter (fun (t,s) -> p1752 ("ext dec3 "^t^" "^s) (dec t s))
    [("text",{|{"value":"x1752"}|}); ("number",{|{"value":1752.5}|});
     ("date",{|{"value":"2027-01-01"}|}); ("list",{|{"value":[1752]}|});
     ("estimate",{|{"value":1752}|}); ("boolean",{|{"value":true}|})];
  let resp fields env = match E1752.decode_response ~fields (parse1752 env) with
    | Ok r -> String.concat "," (List.map (fun (k,v) -> k^"="^js1752 v) r.answers) ^ " usage=" ^
        (match r.usage with Some u -> fo1752 u.inputTokens^"/"^fo1752 u.outputTokens^"/"^fo1752 u.totalTokens | None -> "none")
    | Error e -> "Err "^e.tag^":"^e.message in
  p1752 "ext resp two fields" (resp [("f",parse1752 {|{"type":"text"}|})]
    {|{"result":{"answers":{"f":{"value":"b1752"}},"usage":{"inputTokens":1752,"outputTokens":3504,"totalTokens":5256}}}|});
  p1752 "ext resp extra answer" (resp [("f",parse1752 {|{"type":"text"}|})]
    {|{"result":{"answers":{"g":{"value":"x1752"}}}}|});
  p1752 "ext resp empty env" (resp [("f",parse1752 {|{"type":"text"}|})] {|{}|});
  (* compaction *)
  let module Cp1752 = A1752.Compaction in
  p1752 "comp part full" (match Cp1752.part_of_json (Message.Object [("type",Message.String "compaction");("provider",Message.String "q1752");("id",Message.String "i1752");("encrypted",Message.String "enc1752")]) with
    Some c -> c.provider ^ "/" ^ (match c.id with Some i -> i | None -> "-") | None -> "none");
  p1752 "comp part summary only2" (match Cp1752.part_of_json (Message.Object [("provider",Message.String "p1752")]) with
    Some c -> c.provider | None -> "none");
  p1752 "comp part null" (match Cp1752.part_of_json Message.Null with
    Some _ -> "some" | None -> "none");
  p1752 "comp resp with usage" (match Cp1752.response_of_json (Message.Object [("replacement",Message.Array [Message.Object [("type",Message.String "text")]]);("usage",Message.Object [("inputTokens",Message.Int 3504)])]) with
    Some (r, u) -> string_of_int (List.length r) ^ "/" ^ b1752 (u <> None) | None -> "none");
  p1752 "comp resp scalar" (match Cp1752.response_of_json (Message.Object []) with
    Some _ -> "some" | None -> "none");
  p1752 "comp can forms2" (String.concat "," (List.map (fun m -> b1752 (Cp1752.can_compact ?mechanism:m Cp1752.no_compact_api))
    [Some "trigger"; Some "auto1752"; None]));
  p1752 "comp unsupported trigger2" (match Cp1752.unsupported_compaction ~provider:"p1752" ~route:"r1752" ~mechanism:"trigger1752" () with
    Error m -> m | Ok x -> x.tag ^ "/" ^ x.operation ^ "/" ^ x.message);
  p1752 "comp unsupported endpoint2" (match Cp1752.unsupported_compaction ~provider:"p1752" ~route:"r1752" ~mechanism:"auto1752" () with
    Error m -> m | Ok x -> x.operation ^ "/" ^ x.message);
  (* encoding *)
  let module Re1752 = A1752.Request_encoding in
  p1752 "enc of valid2" (String.concat "," (List.map (fun s -> match Re1752.of_string s with Some e -> Re1752.to_string e | None -> "none")
    ["gzip";"zstd";"BR";"none1752"]));
  p1752 "enc threshold2" (string_of_int (Re1752.fast_gzip_threshold mod 1752));
  p1752 "enc headers gzip" (let (hs, body) = Re1752.headers ~encoding:Re1752.Gzip "hi1752" in
    String.concat "," (List.map (fun (k,v) -> k^"="^v) hs) ^ "|" ^ string_of_int (String.length body));
  p1752 "enc compress small" (match Re1752.compress "x1752" (Some Re1752.Zstd) with Some (_, s) -> string_of_int (String.length s) | None -> "none");
  p1752 "enc compress none enc" (match Re1752.compress "" (Some Re1752.None_encoding) with Some _ -> "some" | None -> "none");
  p1752 "enc decompress plain" (match Re1752.decompress Re1752.Zstd "not-zstd1752" with Some s -> s | None -> "none");
  (* route *)
  let module R1752 = A1752.Route_adapter in
  let proto : (Json.t, string, int) R1752.protocol = { id="p3504";
    body_from=(fun msgs tools -> Json.Object [("msgs",Json.Number (string_of_int (List.length msgs)));
      ("tools",Json.Number (string_of_int (List.length tools)))]);
    body_json=(fun j -> j); frame=(fun s -> if s="" then [] else String.split_on_char '\n' s);
    initial=(fun () -> 0);
    step=(fun st frame -> (st+1, if frame="finish" then
      [Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}]
      else [Turn.Text_delta{id="1";text=frame;native=None}])) } in
  let api = R1752.http ~name:"n1752" ~kind:"k1752" ~protocol:proto ~path:"/v1752/" in
  let model = { R1752.id="m1752"; provider="prov1752"; api } in
  let reqh = R1752.request ~model:{model with api=R1752.with_base_url api "http://h"} ~prompt:"yo1752" in
  p1752 "route compile slash" (match R1752.compile reqh with Ok pr -> pr.url ^ " " ^ js1752 pr.body | Error e -> e.message);
  p1752 "route terminal ok" (match R1752.require_terminal ~route:"r1752"
      [Turn.Text_delta{id="1";text="only1752";native=None};
       Turn.Finish{finish={Turn.reason=Turn.Stop;detail=None;raw=None};usage=None;native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1752 "route terminal no finish" (match R1752.require_terminal ~route:"r1752"
      [Turn.Text_delta{id="1";text="hi1752";native=None}; Turn.Text_delta{id="2";text="more1752";native=None}] with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1752 "route stream empty" (match R1752.stream ~send:(fun ~url:_ ~body:_ -> "finish") reqh with
    Ok evs -> "ok " ^ string_of_int (List.length evs) | Error e -> e.tag^":"^e.message);
  p1752 "route generate finish2" (match R1752.generate ~send:(fun ~url:_ ~body:_ -> "x1752\nfinish") reqh with
    Ok r -> "ok parts=" ^ string_of_int (List.length r.Turn.content) | Error e -> e.message)
   );
   let all1752 = List.rev !collected1752 in
   let slice1752 a1752 b1752 =
     List.filteri (fun i1752 _ -> i1752 >= a1752 && i1752 < b1752) all1752
   in
   check "D1752 1 token sub sum"
     (slice1752 0 8 =
      [
        "0.";
        "-nan";
        "nan";
        "0.";
        "1.183";
        "0.";
        "1752.";
        "0.5" ])
   ;
   check "D1752 2 visible tool-result"
     (slice1752 8 16 =
      [
        "3504.";
        "1752.";
        "0.";
        "0.";
        "{\"type\":\"json\",\"value\":[]}";
        "{\"type\":\"json\",\"value\":{\"a1752\":true}}";
        "{\"type\":\"content\",\"value\":\"x1752\"}";
        "{\"type\":\"Error\",\"value\":1752}" ])
   ;
   check "D1752 3 is-value sanitize"
     (slice1752 16 24 =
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
   check "D1752 4 sanitize json allow repair"
     (slice1752 24 32 =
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
   check "D1752 5 repair parse-partial"
     (slice1752 32 40 =
      [
        "7931373532090078";
        "7f08";
        "e29d84";
        "\"\239\191\189b1752\"";
        "{\"\239\191\189k1752\":3504}";
        "{\"a\":[{\"b1752\":[{\"c1752\":\"1752\239\191\189\"}]}]}";
        "12 0 496 1752 384 0 0 10";
        "{\\\"j\\\":[1752,],}" ])
   ;
   check "D1752 6 parse-partial shapes"
     (slice1752 40 48 =
      [
        "{'k':3504}";
        "\\\"\\\\ud800\\\\udc00\\\"";
        "\\\"\\\\u1752x\\\"";
        "\\\"a\\\\fb\\\"";
        "[null,true,]";
        "Malformed:invalid number at position 0";
        "[1752,3504]";
        "{\"a\":1752}" ])
   ;
   check "D1752 7 parse-partial allow merge"
     (slice1752 48 56 =
      [
        "\"x1752\"";
        "[]";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "Malformed:invalid number at position 0";
        "[]";
        "Malformed:invalid number at position 0";
        "1752" ])
   ;
   check "D1752 8 merge cost-matches"
     (slice1752 56 64 =
      [
        "Malformed:invalid number at position 0";
        "\"s1752\"";
        "[1752,3504]";
        "{}";
        "[1752e-999]";
        "[1752]";
        "\"s1752\"";
        "1752" ])
   ;
   check "D1752 9 cost-matches ops"
     (slice1752 64 72 =
      [
        "true";
        "[1752]";
        "Infinity";
        "-Infinity";
        "1752";
        "[1752]";
        "{\"a\":3504}";
        "{\"a\":[3504]}" ])
   ;
   check "D1752 10 override factor"
     (slice1752 72 80 =
      [
        "{\"a\":1752,\"b\":3504,\"c\":5256}";
        "{\"a\":1752}";
        "{\"a\":{\"b\":{\"d\":3504},\"c\":3504}}";
        "{\"a\":3504,\"when\":{\"x\":1752}}";
        "{\"a\":1752}";
        "true";
        "true";
        "None" ])
   ;
   check "D1752 11 factor estimate"
     (slice1752 80 88 =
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
   check "D1752 12 estimate facts trim encode"
     (slice1752 88 96 =
      [
        "false";
        "{\"price\":1752,\"overrides\":\"x1752\"}";
        "{\"price\":1752,\"overrides\":[1752]}";
        "{\"price\":5256,\"overrides\":[{\"price\":3504},{\"when\":{},\"price\":5256}],\"when\":{}}";
        "{\"price\":3504,\"overrides\":[{\"when\":{\"x\":{\"equals\":1752}},\"price\":3504},{\"price\":5256}],\"when\":{\"x\":{\"equals\":1752}}}";
        "1.";
        "3504.";
        "1." ])
   ;
   check "D1752 13 encode valid-url"
     (slice1752 96 104 =
      [
        "1.";
        "1752.";
        "1.";
        "1752.";
        "0.";
        "3504.";
        "0.";
        "1752." ])
   ;
   check "D1752 14 valid-url query endpoint"
     (slice1752 104 112 =
      [
        "0.";
        "3504.";
        "nan";
        "serviceTier=priority1752,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "cacheTTL=1752h,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "context=3504.,batch=false,date=2027-01-01,utcDays=1,utcHours=0";
        "http://h1752/api";
        "" ])
   ;
   check "D1752 15 endpoint normalize"
     (slice1752 112 120 =
      [
        "a%2Fb%3Fc%23d";
        "~1752._-";
        "x%20y%25z1752";
        "true";
        "true";
        "true";
        "true";
        "true" ])
   ;
   check "D1752 16 normalize fold"
     (slice1752 120 128 =
      [
        "true";
        "true";
        "true";
        "http://h/p?x=1752#frag&z=";
        "http://h/p?b=v1752";
        "http://h/p?a=1752&b=3504";
        "http://h/p?a=1752&a=3504";
        "http://h/api/v1752" ])
   ;
   check "D1752 17 fold secret auth"
     (slice1752 128 136 =
      [
        "http://h/v1752/?a=1752&a=3504";
        "InvalidRequest: Invalid request URL: ";
        "user:[text:first1752] | assistant:[call:c1752/f1752] | tool:[res:c1752/f1752={\"type\":\"text\",\"value\":\"ok1752\"}]";
        "assistant:[call:1752/h1752] | tool:[res:1752/h1752={\"type\":\"text\",\"value\":\"ok1752\"}]";
        "assistant:[call:1752/f,call:3504/g] | tool:[res:1752/f={\"type\":\"text\",\"value\":\"a1752\"},res:3504/g={\"type\":\"text\",\"value\":\"dup1752\"}]";
        "developer:[text:dev1752]";
        "user:[file:{\"uri\":\"u1752.pdf\",\"mime\":\"application/pdf\"}]";
        "assistant:[call:1752/f] | tool:[res:1752/f={\"type\":\"text\",\"value\":\"x1752\"}]" ])
   ;
   check "D1752 18 auth headers api-key"
     (slice1752 136 144 =
      [
        "user:[text:mid1752] | tool:[res:1752/f={\"type\":\"text\",\"value\":\"x1752\"}]";
        "T:a1752b1752,R:r1752";
        "none";
        "Some:part1752";
        "t1752a,t1752a";
        "T:ghost1752";
        "T:fin1752b1752";
        "R:r1752" ])
   ;
   check "D1752 19 auth custom media kind"
     (slice1752 144 152 =
      [
        "falsefalse<redacted>\"<redacted>\"";
        "1752";
        "X-A=1752,x-a=3504,x-c=5256";
        "X-B=3504";
        "Ok authorization=Bearer  ";
        "Ok =v1752";
        "Ok authorization=Bearer v1752";
        "Ok " ])
   ;
   check "D1752 20 media detect extension"
     (slice1752 152 160 =
      [
        "Ok authorization=Bearer env1752";
        "Err :Missing auth credential: ";
        "Ok a=1752,b=3504";
        "Ok b=1752";
        "Authentication:Missing auth credential: ";
        "Err K1752:K1752 is not set";
        "image,audio,video,document,document,image";
        "image/gif" ])
   ;
   check "D1752 21 media data-url base64"
     (slice1752 160 168 =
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
   check "D1752 22 base64 make inline"
     (slice1752 168 176 =
      [
        "none";
        "image/jpeg";
        "image/png";
        "image/jpeg|b64:/9j/1752";
        "audio/mpeg|b64:SUQz";
        "image/png|b64:QQ";
        "Invalid:Media data URLs must contain a MIME type and base64 data";
        "image/png|b64:QQ==" ])
   ;
   check "D1752 23 inline source asset"
     (slice1752 176 184 =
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
   check "D1752 24 asset gateway resolve"
     (slice1752 184 192 =
      [
        "41";
        "eA==,eHk=,eHl6,//4=,MTc1Mg==";
        "application/octet-stream|url:https://h/x1752.png";
        "Invalid:Media data needs a mediaType because its type cannot be detected";
        "application/octet-stream|url:https://h/x1752.gif";
        "image/jpeg|/9g=|data:image/jpeg;base64,/9g=";
        "none";
        "true,true,false,false" ])
   ;
   check "D1752 25 resolve select cache"
     (slice1752 192 200 =
      [
        "{\"type\":\"bytes\",\"data\":\"\",\"mediaType\":\"image/png\"}";
        "{\"type\":\"url\",\"url\":\"https://h/y1752.png\"}";
        "{\"type\":\"ref\",\"provider\":\"google\",\"id\":\"f1752\"}";
        "{\"source\":{\"type\":\"url\",\"url\":\"https://h/a1752.png\",\"mediaType\":\"image/png\"}}";
        "none";
        "None";
        "image/png|url:https://h/t1752.png";
        "all" ])
   ;
   check "D1752 26 cache manual breakpoints"
     (slice1752 200 208 =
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
   check "D1752 27 breakpoints places partial"
     (slice1752 208 216 =
      [
        "true false none";
        "tools[ns1752(1),b1752*] sys[text*] msgs[assistant:text,user:image*]";
        "tools[t1752*] sys[text] msgs[user:text*+text]";
        "tools[] sys[] msgs[]";
        "1 0 4";
        "{\"type\":\"ephemeral\"}";
        "none/none";
        "true" ])
   ;
   check "D1752 28 partial extraction"
     (slice1752 216 224 =
      [
        "";
        "1 1 1";
        "{\"text\":\"hi1752\"}";
        "";
        "none";
        "new1752";
        "old1752";
        "cloudflare-workers-ai|Cloudflare Run|9" ])
   ;
   check "D1752 29 extraction decode response"
     (slice1752 224 232 =
      [
        "/a/b/c1752|//";
        "{\"model\":\"m1752\",\"state\":\"input1752\",\"fields\":{\"h1752\":{\"type\":\"text\"},\"i1752\":{\"type\":\"list\"}}}";
        "ok";
        "true,true,true,true";
        "{\"value\":\"x1752\"}";
        "{\"value\":1752.5}";
        "{\"value\":\"2027-01-01\"}";
        "{\"value\":[1752]}" ])
   ;
   check "D1752 30 compaction encoding"
     (slice1752 232 240 =
      [
        "Error";
        "Error";
        "f={\"value\":\"b1752\"} usage=None/None/None";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "Err InvalidOutput:Cloudflare Run returned no answer for f";
        "q1752/i1752";
        "none";
        "none" ])
   ;
   check "D1752 31 encoding route"
     (slice1752 240 248 =
      [
        "1/true";
        "none";
        "false,false,false";
        "Unknown compaction mechanism: trigger1752";
        "Unknown compaction mechanism: auto1752";
        "gzip,zstd,none,none";
        "8";
        "content-type=application/json,content-encoding=gzip|26" ])
   ;
   check "D1752 32 route terminal stream"
     (slice1752 248 256 =
      [
        "18";
        "none";
        "none";
        "http://h/v1752/ {\"msgs\":1,\"tools\":0}";
        "ok 2";
        "Provider:The provider response ended unexpectedly.";
        "ok 1";
        "ok parts=1" ]))
  ;
  (* D1753 Provider_openai four-hundred-fourteenth
     deep boundary remainder: rotation D1750
     Provider_openai four-hundred-thirteenth/D1751
     Provider_gemini four-hundred-thirteenth/D1752
     Ai_core four-hundred-fourteenth, this
     Provider_openai four-hundred-fourteenth, next
     D1754 Provider_gemini four-hundred-fourteenth;
     self-take continuation into slice_c
     per muse 113333/113345 ruling (slice_b
     frozen untouched, slice_a frozen at
     D1122), D1750-D1752 delivered awaiting
     muse booking, no pause.
     explore measured Provider_openai 2004 lines with
     four hundred and thirteen prior faces still has
     a full remainder (160/256 values differ
     from D1750 after rotation normalization,
     generic-numeric 138/256), so no fallback.
     Pins flipped spellings/shapes vs D1750 with
     1753/3506 values (gen1753 flips 255/255
     gen576 pairs forward a->b, same base
     direction as D1747, opposite D1750;
     no exception, tier missing measured
     forward-noexc 0,
     forward+single best 0 pair113,
     reverse-noexc 238,
     reverse+single best 237 pair0, unique
     no-exception zero tier forward,
     illegal-backslash spelling absent,
     no normalization needed,
     illegal-backslash baseline 0 in slice_c,
     no new invalid escape,
     escapes only quote/backslash/n/r/t,
     see gen1753.py):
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
     (per-label detail in body1753.inc /
     labels1753.json). codemode skipped.
     Explore-first against the verbatim lib copy
     (probe/explore.out, 256 values). Residuals
     pinned as-is for muse ruling: report.md. *)
  (let module P1753 = Provider_openai in
  let js1753 = P1753.json_to_string in
  let obj1753 f1753 = Message.Object f1753 in
  let str1753 s1753 = Message.String s1753 in
  let so1753 = function None -> "None" | Some s1753 -> "Some " ^ s1753 in
  let fo1753 = function
    | None -> "None" | Some f1753 -> "Some " ^ string_of_float f1753 in
  let io1753 = function
    | None -> "None" | Some i1753 -> "Some " ^ string_of_int i1753 in
  let b1753 = string_of_bool in
  let req1753 ?(provider1753 = "openai") ?(base_url1753 = "")
      ?(model1753 = "m1753") msgs1753 =
    { (P1753.default_request ~provider:provider1753 ~model:model1753 msgs1753)
      with P1753.base_url = base_url1753 } in
  let err1753 (e1753 : P1753.error) =
    Printf.sprintf
      "problem=%s msg=%s status=%s code=%s body=%s http=%s retry=%s cause=%s"
      e1753.problem e1753.message (io1753 e1753.status) (so1753 e1753.code)
      (so1753 e1753.body)
      (match e1753.http with
       | None -> "None"
       | Some h1753 ->
           h1753.Provider_error.url ^ "/" ^ string_of_int h1753.status ^ "/"
           ^ String.concat ","
               (List.map (fun (k1753, v1753) -> k1753 ^ "=" ^ v1753) h1753.headers))
      (io1753 e1753.retry_after_ms) (so1753 e1753.cause) in
  let usage1753 = function
    | None -> "None"
    | Some (u1753 : Turn.usage) ->
        Printf.sprintf "in=%s out=%s nonc=%s cr=%s cw=%s rs=%s tot=%s cost=%s src=%s"
          (fo1753 u1753.inputTokens) (fo1753 u1753.outputTokens)
          (fo1753 u1753.nonCachedInputTokens) (fo1753 u1753.cacheReadInputTokens)
          (fo1753 u1753.cacheWriteInputTokens) (fo1753 u1753.reasoningTokens)
          (fo1753 u1753.totalTokens) (fo1753 u1753.cost_usd)
          (match u1753.cost_source with None -> "-" | Some s1753 -> s1753) in
  let ev1753 = function
    | Turn.Text_start t1753 -> "Text_start " ^ t1753.id
    | Turn.Text_delta t1753 -> "Text_delta " ^ t1753.id ^ " " ^ t1753.text
    | Turn.Text_end t1753 -> "Text_end " ^ t1753.id
    | Turn.Reasoning_start t1753 -> "Reasoning_start " ^ t1753.id
    | Turn.Reasoning_delta t1753 ->
        "Reasoning_delta " ^ t1753.id ^ " " ^ t1753.text
    | Turn.Reasoning_end t1753 -> "Reasoning_end " ^ t1753.id
    | Turn.Tool_input_start t1753 -> "Tool_input_start " ^ t1753.id ^ " " ^ t1753.name
    | Turn.Tool_input_delta t1753 ->
        "Tool_input_delta " ^ t1753.id ^ " " ^ t1753.name ^ " " ^ t1753.text
    | Turn.Tool_input_end t1753 -> "Tool_input_end " ^ t1753.id ^ " " ^ t1753.name
    | Turn.Tool_input_error t1753 ->
        "Tool_input_error " ^ t1753.id ^ " " ^ t1753.name ^ " raw=" ^ t1753.raw
    | Turn.Tool_call t1753 ->
        "Tool_call " ^ t1753.id ^ " " ^ t1753.name ^ " " ^ js1753 t1753.input
        ^ " pe=" ^ (match t1753.providerExecuted with
                    | None -> "-" | Some x1753 -> b1753 x1753)
        ^ " nat=" ^ (match t1753.native with
                     | None -> "-" | Some ns1753 -> js1753 (obj1753 ns1753))
    | Turn.Finish t1753 ->
        "Finish " ^ Turn.finish_reason_to_string t1753.finish.Turn.reason
        ^ " raw=" ^ Option.value t1753.finish.Turn.raw ~default:"-"
        ^ " usage=" ^ usage1753 t1753.usage
    | Turn.Raw r1753 -> "Raw " ^ js1753 r1753
    | _ -> "Other" in
  let evs1753 = function
    | Ok es1753 ->
        "Ok[" ^ string_of_int (List.length es1753) ^ "] "
        ^ String.concat " | " (List.map ev1753 es1753)
    | Error e1753 -> "Error " ^ err1753 e1753 in
  let seq1753 ?(require1753 = true) ?(raw1753 = false) payloads1753 =
    let parser1753 =
      P1753.create_parser ~require_finish_reason:require1753
        ~include_raw:raw1753 () in
    let steps1753 =
      List.map (fun p1753 -> evs1753 (P1753.step parser1753 p1753)) payloads1753 in
    String.concat " ;; " steps1753
    ^ " ;; finish: " ^ evs1753 (P1753.finish_events parser1753) in
  let sse1753 ?(require1753 = true) ?(raw1753 = false) body1753 =
    evs1753
      (P1753.parse_sse ~require_finish_reason:require1753 ~include_raw:raw1753
         body1753) in
  let expl1753 = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets t1753 ->
        "targets[" ^ String.concat "," t1753.targets ^ "]cap="
        ^ io1753 t1753.max_breakpoints in
  let asset1753 source1753 mt1753 : Ai_core.Media.asset =
    { source = source1753; media_type = mt1753 } in
  let bytes1753 mt1753 data1753 =
    asset1753 (Ai_core.Media.Bytes { data = data1753; media_type = mt1753 }) mt1753 in
  let b64_1753 mt1753 data1753 =
    asset1753 (Ai_core.Media.Base64 { data = data1753; media_type = mt1753 }) mt1753 in
  let url1753 mt1753 u1753 =
    asset1753
      (Ai_core.Media.Url { url = u1753; media_type = Some mt1753; expires_at = None })
      mt1753 in
  let ref1753 mt1753 =
    asset1753
      (Ai_core.Media.Ref { provider = "p"; id = "i"; media_type = Some mt1753 })
      mt1753 in
  let try1753 f1753 = try js1753 (f1753 ()) with Failure m1753 -> "Failure:" ^ m1753 in
  let text1753 t1753 = Ai_core.Content_part.Text t1753 in
  let med1753 ?filename1753 a1753 =
    Ai_core.Content_part.Media { asset = a1753; filename = filename1753; native = None } in
  let marker1753 = Some (obj1753 [ ("type", str1753 "ephemeral") ]) in
  let asst1753 ?(text1753 = "") ?reasoning1753 ?(parts1753 = []) ?(calls1753 = []) () =
    P1753.Assistant
      { text = text1753; reasoning = reasoning1753; reasoning_parts = parts1753;
        tool_calls = calls1753 } in
  let call1753 id1753 name1753 input1753 : P1753.tool_call =
    { id = id1753; name = name1753; input = input1753; native = None } in
  let tool1753 name1753 =
    P1753.make_tool ~name:name1753 ~description:"d" ~input_schema:(obj1753 []) () in
  let body1753 r1753 = try1753 (fun () -> P1753.body r1753) in
  let schema1753 =
    obj1753
      [ ("type", str1753 "object");
        ("properties", obj1753 [ ("input", obj1753 [ ("type", str1753 "string") ]) ]);
        ("required", Message.Array [ str1753 "input" ]) ] in
  let ff1753 name1753 =
    P1753.make_tool ~name:name1753 ~description:"d" ~input_schema:schema1753
      ~freeform:(Ai_freeform.Text None) () in
  let show_expl1753 r1753 = expl1753 (P1753.explicit_of_request r1753) in
  let fr1753 r1753 =
    match P1753.map_finish_reason r1753 with
    | Ok f1753 -> Turn.finish_reason_to_string f1753
    | Error e1753 -> "Error:" ^ e1753.problem ^ ":" ^ e1753.message in
   let collected1753 = ref [] in
   let p1753 _label1753 value1753 = collected1753 := value1753 :: !collected1753 in
  (
  p1753 "consts rev" (P1753.path ^ "|" ^ P1753.default_base_url ^ "|" ^ P1753.adapter);
  p1753 "body empty model slash" (body1753 (req1753 ~model1753:"1753@Model:1753;z=3506" []));
  p1753 "js float 0" (js1753 (Message.Float (1753.375)));
  p1753 "js float 1" (js1753 (Message.Float (-1.753)));
  p1753 "js float 2" (js1753 (Message.Float (17.53e11)));
  p1753 "js float 3" (js1753 (Message.Float (-3.506e14)));
  p1753 "js float 4" (js1753 (Message.Float (1753.3506)));
  p1753 "js float 5" (js1753 (Message.Float (2e-323)));
  p1753 "js float 6" (js1753 (Message.Float (17.53e-308)));
  p1753 "js float 7" (js1753 (Message.Float (2.2250738585072014e-308)));
  p1753 "mj '00'" (js1753 (P1753.message_of_json (Json.Number "175300")));
  p1753 "mj '-00'" (js1753 (P1753.message_of_json (Json.Number "+1753.5")));
  p1753 "mj '+2'" (js1753 (P1753.message_of_json (Json.Number "1753E3")));
  p1753 "mj '007'" (js1753 (P1753.message_of_json (Json.Number "1753_000_1753")));
  p1753 "mj '2.'" (js1753 (P1753.message_of_json (Json.Number "1753.e2")));
  p1753 "mj '.25'" (js1753 (P1753.message_of_json (Json.Number "-.1753")));
  p1753 "mj '2e'" (js1753 (P1753.message_of_json (Json.Number "1753e")));
  p1753 "mj '2e-'" (js1753 (P1753.message_of_json (Json.Number "1753e+")));
  p1753 "mj '0x1f'" (js1753 (P1753.message_of_json (Json.Number "0b101")));
  p1753 "mj '2_000'" (js1753 (P1753.message_of_json (Json.Number "1753_")));
  p1753 "jom 0.2" (Json.to_string (P1753.json_of_message (Message.Float (0.))));
  p1753 "jom 2e6" (Json.to_string (P1753.json_of_message (Message.Float (-17.53e5))));
  p1753 "jom 2e7" (Json.to_string (P1753.json_of_message (Message.Float (17.53e-7))));
  p1753 "jom -2e-7" (Json.to_string (P1753.json_of_message (Message.Float (2.718281828459045))));
  p1753 "jom 5.49175313506175323" (Json.to_string (P1753.json_of_message (Message.Float (nan))));
  p1753 "jom nan" (Json.to_string (P1753.json_of_message (Message.Float (neg_infinity))));
  p1753 "jom infinity" (Json.to_string (P1753.json_of_message (Message.Float (1753.1753))));
  p1753 "jom neg_infinity" (Json.to_string (P1753.json_of_message (Message.Float (-175317531753175317531753.))));
  p1753 "field shape" (js1753 (obj1753 (P1753.opt_field "aa1753" (Some Message.Null) [("bb1753", Message.Int 1753)])));
  p1753 "field shape" (io1753 (P1753.int_field "nn1753" (obj1753 [("nn1753", Message.Bool false)])));
  p1753 "native header" ((match P1753.native_header (Some [("a", obj1753 [("header", Message.Array [])])]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "native header" ((match P1753.native_header (Some [("a", str1753 "header")]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "native header" ((match P1753.native_header (Some [("a", obj1753 [("header", Message.Int 3506)]); ("b", obj1753 [("header", Message.Array [str1753 "h1753"])])]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "native header" ((match P1753.native_header (Some [("a", obj1753 [("Header", str1753 "cap1753")])]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "native header" ((match P1753.native_header (Some [("a", obj1753 [("header", obj1753 [("z1753", str1753 "nested1753")])])]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "native header" ((match P1753.native_header (Some [("k1753", obj1753 [("header", obj1753 [])])]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "native header" ((match P1753.native_header (Some [("a", obj1753 [("header", Message.Null); ("header", str1753 "second1753")])]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "native header" ((match P1753.native_header (Some [("header", obj1753 [("header", str1753 "deep1753")])]) with None -> "None" | Some j1753 -> Json.to_string j1753));
  p1753 "audio audio/aac1753" (P1753.audio_format "audio/opus1753");
  p1753 "audio audio/x-aac1753" (P1753.audio_format "audio/x-opus1753");
  p1753 "audio audio/xx-aac1753" (P1753.audio_format "audio/vnd.opus1753");
  p1753 "audio audio/X-AAC1753" (P1753.audio_format "Audio/Opus1753");
  p1753 "audio aac" (P1753.audio_format "opus");
  p1753 "audio x-flac" (P1753.audio_format "x-opus");
  p1753 "audio audio/vnd.wave;codecs=1753" (P1753.audio_format "audio/ogg; codecs=1753");
  p1753 "audio audio/" (P1753.audio_format "audio1753");
  p1753 "audio /" (P1753.audio_format "1753/");
  p1753 "audio " (P1753.audio_format " ");
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (bytes1753 "image/jxl1753" "zz1753") None));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (b64_1753 "image/bmp1753" "Qk0=") (Some "x1753.bmp")));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (url1753 "video/webm1753" "http://v1753") None));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (bytes1753 "video/mov1753" "zz1753") None));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (ref1753 "audio/mpeg1753") None));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (ref1753 "image/gif1753") (Some "n1753.gif")));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (bytes1753 "text/csv1753" "a,1753") None));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (url1753 "audio/mpeg" "http://j1753") None));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (bytes1753 "audio/aac1753" "zz1753") (Some "a1753.aac")));
  p1753 "media" (try1753 (fun () -> P1753.lower_media_part (b64_1753 "audio/opus1753" "T2dn") None));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content None [text1753 "a1753"; text1753 "b1753"]));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content marker1753 [text1753 "m1753"; med1753 (bytes1753 "image/png" "zz")]));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content None [med1753 (url1753 "image/png" "http://i"); med1753 (url1753 "image/jpeg" "http://j")]));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content marker1753 []));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content None [text1753 ""]));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content None [med1753 (url1753 "image/png" "http://i"); text1753 "after1753"]));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content marker1753 [text1753 "x1753"]));
  p1753 "luc" (try1753 (fun () -> P1753.lower_user_content (Some (obj1753 [("type", str1753 "ephemeral"); ("ttl", str1753 "1753")])) [text1753 "b1753"]));
  p1753 "wrap lower" (P1753.wrap_system_update "&1753;");
  p1753 "wrap lower" (P1753.wrap_system_update "\"1753\" & 'x'");
  p1753 "wrap lower" (P1753.wrap_system_update "&quot;1753&quot;");
  p1753 "wrap lower" (try1753 (fun () -> P1753.lower_message (P1753.System "\r1753")));
  p1753 "wrap lower" (try1753 (fun () -> P1753.lower_message (P1753.User "\t u1753 \n")));
  p1753 "wrap lower" (try1753 (fun () -> P1753.lower_message (P1753.System_update "  ")));
  p1753 "wrap lower" (try1753 (fun () -> P1753.lower_message ~groq:true (P1753.System_update "x1753")));
  p1753 "wrap lower" (try1753 (fun () -> P1753.lower_message (P1753.User_content [])));
  p1753 "wrap lower" (try1753 (fun () -> P1753.lower_message (P1753.User_content [text1753 "h1753"; text1753 "i1753"])));
  p1753 "wrap lower" (try1753 (fun () -> P1753.lower_message ~custom:(P1753.custom_tools [ff1753 "f1753"] ["grammar1753"]) (P1753.User "u1753")));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message (asst1753 ~text1753:"a1753" ~reasoning1753:"r1753" ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message (asst1753 ~reasoning1753:"" ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message ~groq:true (asst1753 ~reasoning1753:"r1753" ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message (asst1753 ~calls1753:[call1753 "1753" "f1753" (Message.Array [Message.Int 1753])] ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message (asst1753 ~text1753:"t" ~calls1753:[call1753 "1" "f" (obj1753 [("n1753", str1753 "v1753")])] ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message (asst1753 ~calls1753:[call1753 "1" "f" (Message.Float 17.53); call1753 "22" "g" (Message.Bool false)] ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message ~custom:(P1753.custom_tools [ff1753 "f1753"] ["text"]) (asst1753 ~calls1753:[call1753 "1" "f" (obj1753 [("input", str1753 "hi1753")])] ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message ~custom:(P1753.custom_tools [ff1753 "f1753"] ["text"]) (asst1753 ~calls1753:[call1753 "1" "f" (obj1753 [("input", Message.Null)])] ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message ~custom:(P1753.custom_tools [ff1753 "f1753"] ["text"]) (asst1753 ~calls1753:[call1753 "1" "g" (obj1753 [("input", obj1753 [])])] ())));
  p1753 "assistant" (try1753 (fun () -> P1753.lower_message (asst1753 ~parts1753:[("p1753", None); ("q1753", Some [("openai", obj1753 [("k1753", str1753 "v1753")])])] ~text1753:"t1753" ())));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Tool_result {id="x1753"; content="r1753"})));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Tool_result {id=" "; content=" "})));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Tool_result_content {id="1"; content=[med1753 (url1753 "image/png" "http://i"); text1753 "cap1753 tail"]})));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Tool_result_content {id="1"; content=[text1753 "only1753"]})));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Assistant_content [])));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Assistant_content [text1753 "a1753"; med1753 (url1753 "image/png" "http://i")])));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Assistant_compaction {provider="r1753"; id=None; encrypted=Some "e1753"; text=None})));
  p1753 "toolcontent" (try1753 (fun () -> P1753.lower_message (P1753.Effort_update (Some "low1753"))));
  p1753 "cached" (try1753 (fun () -> P1753.lower_message_cached marker1753 (P1753.System "s1753")));
  p1753 "cached" (try1753 (fun () -> P1753.lower_message_cached None (P1753.User_content [text1753 "c1753"])));
  p1753 "cached" (try1753 (fun () -> P1753.lower_message_cached marker1753 (P1753.User "u1753")));
  p1753 "cached" (try1753 (fun () -> P1753.lower_message_cached marker1753 (P1753.User_content [text1753 "a1753"; text1753 "b1753"])));
  p1753 "cached" (try1753 (fun () -> P1753.lower_message_cached marker1753 (asst1753 ~text1753:"t1753" ~reasoning1753:"r1753" ())));
  p1753 "cached" (try1753 (fun () -> P1753.lower_message_cached marker1753 (P1753.Tool_result {id="1"; content="r1753"})));
  p1753 "cached" (js1753 (Message.Array (P1753.lower_messages_cached marker1753 (P1753.User "u1753"))));
  p1753 "cached" (js1753 (Message.Array (P1753.lower_messages_cached None (P1753.Tool_result_content {id="1"; content=[text1753 "a1753"; text1753 "b1753"]}))));
  p1753 "cached" (js1753 (Message.Array (P1753.lower_messages_cached None (P1753.User_content [med1753 (url1753 "image/png" "http://i")]))));
  p1753 "cached" (try1753 (fun () -> P1753.lower_message_cached marker1753 (P1753.System_update "x1753")));
  p1753 "has tool" (b1753 (P1753.has_tool_history [P1753.Tool_result {id="1"; content="r1753"}]));
  p1753 "has tool" (b1753 (P1753.has_tool_history [asst1753 ~calls1753:[call1753 "1" "f1753" (obj1753 [])] ()]));
  p1753 "has tool" (b1753 (P1753.has_tool_history [P1753.System_update "x1753"]));
  p1753 "has tool" (b1753 (P1753.has_tool_history [P1753.Assistant_content [med1753 (url1753 "image/png" "http://i")]]));
  p1753 "has tool" (b1753 (P1753.has_tool_history [asst1753 ~parts1753:[("p1753", None)] ()]));
  p1753 "has tool" (b1753 (P1753.has_tool_history [P1753.User "u1753"; P1753.Tool_result_content {id="1"; content=[text1753 "r1753"]}]));
  p1753 "contains" (b1753 (P1753.contains_sub "17535" "55"));
  p1753 "contains" (b1753 (P1753.contains_sub "abc" "c1753"));
  p1753 "contains" (b1753 (P1753.contains_sub "" "1753"));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"groq1753" ~base_url1753:"" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"groq1753" ~base_url1753:"" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"groq1753" ~base_url1753:"" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"openrouter1753" ~base_url1753:"" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"openrouter1753" ~base_url1753:"" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"openrouter1753" ~base_url1753:"" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"together1753" ~base_url1753:"" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"together1753" ~base_url1753:"" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"together1753" ~base_url1753:"" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"fireworks1753" ~base_url1753:"" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"fireworks1753" ~base_url1753:"" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"fireworks1753" ~base_url1753:"" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"cerebras1753" ~base_url1753:"" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"cerebras1753" ~base_url1753:"" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"cerebras1753" ~base_url1753:"" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"xai1753" ~base_url1753:"" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"xai1753" ~base_url1753:"" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"xai1753" ~base_url1753:"" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"perplexity1753" ~base_url1753:"" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"perplexity1753" ~base_url1753:"" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"perplexity1753" ~base_url1753:"" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"x" ~base_url1753:"https://api.z.ai/api/paas/v4" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"x" ~base_url1753:"https://api.deepseek.com/v1" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"x" ~base_url1753:"https://api.deepseek.com/v1" [])));
  p1753 "detect" (P1753.max_tokens_field (req1753 ~provider1753:"x" ~base_url1753:"https://api.moonshot.cn/v1" []) ^ "/" ^ b1753 (P1753.supports_store (req1753 ~provider1753:"x" ~base_url1753:"https://api.z.ai/api/paas/v4" [])) ^ "/" ^ b1753 (P1753.supports_strict_mode (req1753 ~provider1753:"x" ~base_url1753:"https://api.z.ai/api/paas/v4" [])));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"openai" ~base_url1753:"" ~model1753:"gpt-1753" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"digitalocean" ~base_url1753:"" ~model1753:"m1753" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"openrouter" ~base_url1753:"" ~model1753:"anthropic/claude-1753" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"openrouter" ~base_url1753:"" ~model1753:"openai/gpt-1753-mini" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"alibaba" ~base_url1753:"" ~model1753:"qwen3-1753-max" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"alibaba" ~base_url1753:"" ~model1753:"qwq-1753" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"alibaba" ~base_url1753:"" ~model1753:"glm-1753" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"x" ~base_url1753:"https://openrouter.ai/api/v1" ~model1753:"google/gemini-1753" []));
  p1753 "explicit" (show_expl1753 (req1753 ~provider1753:"x" ~base_url1753:"https://inference.do-ai.run/v1" ~model1753:"claude1753" []));
  p1753 "split" ((let (s1753,o1753,r1753)=P1753.split_system [P1753.System "a1753"] in String.concat "+" s1753 ^ "@" ^ string_of_int o1753 ^ "/" ^ string_of_int (List.length r1753)));
  p1753 "split" ((let (s1753,o1753,r1753)=P1753.split_system [P1753.System_update "x1753"; P1753.System "a1753"; P1753.User "u"] in String.concat "+" s1753 ^ "@" ^ string_of_int o1753 ^ "/" ^ string_of_int (List.length r1753)));
  p1753 "split" ((let (s1753,o1753,r1753)=P1753.split_system [P1753.User "u"; P1753.System_update "x1753"] in String.concat "+" s1753 ^ "@" ^ string_of_int o1753 ^ "/" ^ string_of_int (List.length r1753)));
  p1753 "split" ((let (s1753,o1753,r1753)=P1753.split_system [P1753.System ""; P1753.User "u"; P1753.System "d1753"] in String.concat "+" s1753 ^ "@" ^ string_of_int o1753 ^ "/" ^ string_of_int (List.length r1753)));
  p1753 "abstract" ((let a1753=P1753.abstract_message (P1753.System "s1753") in a1753.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1753 -> pt1753.Ai_core.Cache_policy.kind) a1753.content)));
  p1753 "abstract" ((let a1753=P1753.abstract_message (P1753.User "u1753") in a1753.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1753 -> pt1753.Ai_core.Cache_policy.kind) a1753.content)));
  p1753 "abstract" ((let a1753=P1753.abstract_message (P1753.Tool_result {id="1"; content="r1753"}) in a1753.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1753 -> pt1753.Ai_core.Cache_policy.kind) a1753.content)));
  p1753 "abstract" ((let a1753=P1753.abstract_message (P1753.Assistant_content [text1753 "a1753"]) in a1753.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1753 -> pt1753.Ai_core.Cache_policy.kind) a1753.content)));
  p1753 "abstract" ((let a1753=P1753.abstract_message (P1753.Effort_update None) in a1753.Ai_core.Cache_policy.role ^ ":" ^ String.concat "," (List.map (fun pt1753 -> pt1753.Ai_core.Cache_policy.kind) a1753.content)));
  p1753 "cache" ((let (mm1753,tm1753)=P1753.cache_markers (req1753 [P1753.User "u1753"]) in string_of_int (List.length mm1753) ^ "/" ^ string_of_int (List.length tm1753)));
  p1753 "cache" ((let (mm1753,tm1753)=P1753.cache_markers { (req1753 ~provider1753:"openrouter" [P1753.System "s"; P1753.User "u"]) with P1753.tools=[tool1753 "f1753"] } in String.concat "," (List.map (fun (i1753,m1753)->string_of_int i1753 ^ "=" ^ (match m1753 with None->"-"|Some v1753->js1753 v1753)) mm1753) ^ " tools:" ^ String.concat "," (List.map (function None->"-"|Some v1753->js1753 v1753) tm1753)));
  p1753 "cache" ((let p1753=P1753.cache_placement { (req1753 ~provider1753:"digitalocean" [P1753.System "s"; P1753.User "u"]) with P1753.tools=[tool1753 "f1753"; tool1753 "g1753"] } in string_of_int (List.length p1753.system_hints) ^ "/" ^ string_of_int (List.length p1753.message_hints) ^ "/" ^ string_of_int (List.length p1753.tool_hints)));
  p1753 "cache" (body1753 { (req1753 ~provider1753:"openrouter" [P1753.System "s"; P1753.User "u"]) with P1753.tools=[tool1753 "f1753"] });
  p1753 "cache" (body1753 { (req1753 [P1753.System "s"; P1753.User "u"]) with P1753.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=Some true });
  p1753 "cache" (body1753 { (req1753 [P1753.System "s"; P1753.User "u"]) with P1753.cache=Some Ai_core.Cache_policy.Auto; cache_marker_writer=None });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.max_tokens=Some 1753 });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.temperature=Some 1.753 });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.top_p=Some 1.753; frequency_penalty=Some 1.753; presence_penalty=Some (-1.753) });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.seed=Some 1753; stop=Some ["b1753"] });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.reasoning_effort=Some "low1753" });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.store=Some true });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.parallel_tool_calls=Some false });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.metadata=Some [("k1753","v1753")]; safety_identifier=Some "s1753"; prompt_cache_key=Some "k1753"; service_tier=Some "default1753"; verbosity=Some "low1753" });
  p1753 "body opts" (body1753 { (req1753 [P1753.User "u"]) with P1753.stream_usage=true });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[tool1753 "f1753"] });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[tool1753 "f1753"; tool1753 "g1753"]; tool_choice=Some P1753.Auto });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[tool1753 "f1753"; tool1753 "g1753"]; tool_choice=Some P1753.Required });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[tool1753 "f1753"]; tool_choice=Some P1753.None_choice });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[tool1753 "f1753"]; tool_choice=Some (P1753.Function "g1753") });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tool_choice=Some P1753.Auto });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tool_choice=Some P1753.None_choice });
  p1753 "body tools" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[P1753.make_tool ~name:"" ~description:"" ~input_schema:Message.Null ()] });
  p1753 "body tools" (body1753 { (req1753 ~provider1753:"groq" [P1753.User "u"]) with P1753.groq=true; tools=[tool1753 "f1753"] });
  p1753 "body msgs" (body1753 (req1753 [P1753.System "s1753"; P1753.User "u1753"; asst1753 ~text1753:"a1753" (); P1753.User "v1753"]));
  p1753 "body msgs" (body1753 (req1753 [P1753.User "u"; P1753.System_update "x1753"; P1753.User "v1753"]));
  p1753 "body msgs" (body1753 (req1753 [P1753.System "s1753"; P1753.System_update "x1753"; P1753.User "u"]));
  p1753 "body msgs" (body1753 (req1753 [P1753.System ""; P1753.System "s1753"; P1753.User "u"]));
  p1753 "body msgs" (body1753 { (req1753 [P1753.User "u"]) with P1753.groq=true; reasoning_format=Some "raw"; include_reasoning=Some false; user=Some "u1753" });
  p1753 "body msgs" (body1753 { (req1753 ~model1753:"gpt-oss-1753b" [P1753.User "u"]) with P1753.groq=true });
  p1753 "body msgs" (body1753 { (req1753 [asst1753 ~text1753:"t1753" ~reasoning1753:"r1753" ()]) with P1753.groq=true });
  p1753 "body msgs" (body1753 (req1753 [P1753.Tool_result {id="1"; content="r1753"}; P1753.User "u1753"]));
  p1753 "classify" (err1753 (P1753.classify ~message:"m1753" ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"" ~status:1753 ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"Rate limit exceeded1753" ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"insufficient quota1753" ~status:402 ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"m" ~status:1753 ~code:"invalid api key1753" ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"m" ~status:1753 ~code:"model not found1753" ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"m" ~status:1753 ~retry_after_ms:1753 ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"m" ~status:1753 ~headers:[("retry-after","1753")] ~url:"https://api.openai.com/v1753" ()));
  p1753 "classify" (err1753 (P1753.classify ~message:"Context length exceeded1753" ~status:1753 ()));
  p1753 "http ci" (err1753 (P1753.with_http (P1753.classify ~message:"m1753" ()) ~url:"https://c1753" ~status:1753 ~headers:[]));
  p1753 "http ci" (err1753 (P1753.with_http (P1753.classify ~message:"m1753b" ~status:1753 ()) ~url:"https://d1753" ~status:(-1753) ~headers:[("Z1753","w")]));
  p1753 "http ci" (b1753 (P1753.contains_ci "World1753" "ORL"));
  p1753 "http ci" (b1753 (P1753.contains_ci "World1753" "orld1753 "));
  p1753 "http ci" (b1753 (P1753.contains_ci "" "a"));
  p1753 "http ci" (b1753 (P1753.contains_ci "xyz1753" ""));
  p1753 "finish stop" (fr1753 "STOP");
  p1753 "finish length" (fr1753 "Length");
  p1753 "finish tool_calls" (fr1753 "tool-calls");
  p1753 "finish content_filter" (fr1753 "content-filter");
  p1753 "finish function_call" (fr1753 "function-call");
  p1753 "finish eos" (fr1753 "EOS");
  p1753 "finish end_turn" (fr1753 "end-turn");
  p1753 "finish max_tokens" (fr1753 "max-tokens");
  p1753 "finish refusal" (fr1753 "Refusal");
  p1753 "usage" (fo1753 (P1753.sum_tokens [Some 1753.; Some 17.53]));
  p1753 "usage" (fo1753 (P1753.sum_tokens [Some (-1753.); Some 1753.]));
  p1753 "usage" (usage1753 (P1753.map_usage None));
  p1753 "usage" (usage1753 (P1753.map_usage (Some (obj1753 []))));
  p1753 "usage" (usage1753 (P1753.map_usage (Some (obj1753 [("prompt_tokens",Message.Int 1753);("completion_tokens",Message.Int 1753);("total_tokens",Message.Int 3506)]))));
  p1753 "usage" (usage1753 (P1753.map_usage (Some (obj1753 [("prompt_tokens",Message.Int 1753);("prompt_tokens_details",obj1753 [("cached_tokens",Message.Int 1753)])]))));
  p1753 "usage" (usage1753 (P1753.map_usage (Some (obj1753 [("completion_tokens",Message.Int 1753);("completion_tokens_details",obj1753 [("reasoning_tokens",Message.Int 1753)])]))));
  p1753 "usage" (usage1753 (P1753.map_usage (Some (obj1753 [("prompt_tokens",Message.Float 1753.9);("completion_tokens",str1753 "1753")]))));
  p1753 "usage" (usage1753 (P1753.map_usage (Some (obj1753 [("cost",Message.Float 1.753)]))));
  p1753 "reasoning" ((match P1753.reasoning_delta (obj1753 [("reasoning_content",str1753 "r1753")]) with None->"None"|Some (k1753,t1753)->k1753^"="^t1753));
  p1753 "reasoning" ((match P1753.reasoning_delta (obj1753 [("reasoning",str1753 "r1753")]) with None->"None"|Some (k1753,t1753)->k1753^"="^t1753));
  p1753 "reasoning" ((match P1753.reasoning_delta (obj1753 [("reasoning_text",str1753 "r1753b");("reasoning",str1753 "r1753")]) with None->"None"|Some (k1753,t1753)->k1753^"="^t1753));
  p1753 "reasoning" ((match P1753.reasoning_delta (obj1753 []) with None->"None"|Some (k1753,t1753)->k1753^"="^t1753));
  p1753 "reasoning" (so1753 (P1753.reasoning_detail_text (obj1753 [("reasoning_details",Message.Array [obj1753 [("type",str1753 "reasoning.text");("text",str1753 "T1753")]])]) ~hide_summary:false));
  p1753 "reasoning" (so1753 (P1753.reasoning_detail_text (obj1753 [("reasoning_details",Message.Array [obj1753 [("type",str1753 "summary");("summary",str1753 "S1753")]])]) ~hide_summary:true));
  p1753 "reasoning" (so1753 (P1753.reasoning_detail_text (obj1753 [("reasoning_details",str1753 "x1753")]) ~hide_summary:false));
  p1753 "reasoning" (so1753 (P1753.reasoning_detail_text (obj1753 [("reasoning_details",Message.Array [obj1753 [("type",str1753 "other1753")]])]) ~hide_summary:false));
  p1753 "step" (seq1753 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"e1753\",\"function\":{\"name\":\"g1753\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1753 "step" (seq1753 ["{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1753 "step" (seq1753 ["{\"choices\":[{\"delta\":{\"refusal\":\"no1753\"},\"finish_reason\":\"content_filter\"}]}"; "[DONE]"]);
  p1753 "step" (seq1753 ["{\"error\":{\"message\":\"boom1753\",\"code\":\"c1753\"}}"]);
  p1753 "step" (seq1753 ["garbage1753"; "{\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1753 "step" (seq1753 ["{\"choices\":[{\"delta\":{\"content\":1753},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1753 "step" (seq1753 ["{\"choices\":null}"; "{\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1753 "step" (seq1753 ["{\"choices\":[{\"delta\":null,\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1753 "step" (seq1753 ["{\"choices\":[{\"delta\":{\"content\":\"a1753\",\"reasoning_content\":\"r1753\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1753 "step usage" (seq1753 ["{\"usage\":{\"prompt_tokens\":1753,\"prompt_tokens_details\":{\"cached_tokens\":1753}}}"; "[DONE]"]);
  p1753 "step usage" (seq1753 ["{\"choices\":[{\"delta\":{\"content\":\"a1753\"}}]}"; "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"total_tokens\":3506}}"; "[DONE]"]);
  p1753 "step usage" (seq1753 ~raw1753:true ["{\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"]);
  p1753 "step usage" (seq1753 ["{\"choices\":[{\"delta\":{\"reasoning\":\"r1753\"},\"finish_reason\":\"length\"}]}"; "[DONE]"]);
  p1753 "step usage" (seq1753 ["{\"choices\":[{\"delta\":{\"content\":\"x1753\"},\"finish_reason\":\"eos1753\"}]}"; "[DONE]"]);
  p1753 "step usage" (seq1753 ["{\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"stop\"}],\"usage\":{\"cost\":17.53}}"; "[DONE]"]);
  p1753 "step tools" (seq1753 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"d1753\",\"function\":{\"name\":\"g1753\",\"arguments\":\"{\\\"y\\\":1753}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1753 "step tools" (seq1753 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1753\",\"function\":{\"name\":\"f1753\",\"arguments\":\"{\\\"x1753\\\":\",\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1753\"}}]}}]}"; "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1753 "step tools" (seq1753 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1753\",\"function\":{\"name\":\"f1753\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1753\",\"function\":{\"name\":\"f1753\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1753 "step tools" (seq1753 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1753\",\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1753 "step tools" (seq1753 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":1753,\"function\":{\"name\":\"f1753\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1753 "step tools" (seq1753 ["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1753\",\"function\":{\"name\":\"f1753\",\"arguments\":\"not json1753\"}}]},\"finish_reason\":\"tool_calls\"}]}"; "[DONE]"]);
  p1753 "sse" (sse1753 "id: 1753\ndata: {\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1753 "sse" (sse1753 "retry: 1753\ndata: {\"choices\":[{\"delta\":{\"content\":\"b1753\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n");
  p1753 "sse" (sse1753 "data: [DONE] \n\n");
  p1753 "sse" (sse1753 "");
  p1753 "sse" (sse1753 ~require1753:false "data: {\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"length\"}]}\n\n");
  p1753 "sse" (sse1753 "event: error1753\ndata: {\"error\":{\"message\":\"boom1753\"}}\n\n");
  p1753 "sse" (sse1753 "data: {\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]");
  p1753 "sse" (sse1753 "data: {\"choices\":[{\"delta\":{\"content\":\"a1753\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n");
  p1753 "custom" (String.concat "," (List.map fst (P1753.custom_tools [ff1753 "f1753"] ["text"; "grammar1753"])));
  p1753 "custom" (String.concat "," (List.map fst (P1753.custom_tools [ff1753 "f1753"; ff1753 "g1753"] ["text"])));
  p1753 "custom" (String.concat "," (List.map fst (P1753.custom_tools [ff1753 "f1753"] [])));
  p1753 "custom" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[ff1753 "f1753"]; freeform_formats=["grammar1753"; "text"] });
  p1753 "custom" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[tool1753 "g1753"; ff1753 "f1753"]; freeform_formats=["text"] });
  p1753 "custom" (body1753 { (req1753 [P1753.User "u"; asst1753 ~calls1753:[call1753 "c1" "f1753" (obj1753 [("input",str1753 "hi1753")])] ()]) with P1753.tools=[ff1753 "f1753"]; freeform_formats=["text"] });
  p1753 "tail" (body1753 (req1753 ~provider1753:"openrouter" ~base_url1753:"https://example.org/v1753" ~model1753:"org1753/m1753" [P1753.User "u"]));
  p1753 "tail" (js1753 (Message.Array [Message.Array [Message.Int 1753]; Message.Null; str1753 "y1753"]));
  p1753 "tail" (seq1753 ["{\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"stop\"}]}"; "[DONE]"; "{\"error\":{\"message\":\"late1753\"}}"]);
  p1753 "tail" (usage1753 (P1753.map_usage (Some (obj1753 [("cost",Message.Float 1.753);("prompt_tokens",Message.Int 3506)]))));
  p1753 "tail" (fr1753 "length1753");
  p1753 "tail" (P1753.audio_format "audio/ogg; codecs=opus1753");
  p1753 "tail" (try1753 (fun () -> P1753.lower_message (P1753.User_content [med1753 (url1753 "image/png" "http://i"); text1753 "cap1753"])));
  p1753 "tail" (body1753 { (req1753 [P1753.User "u"]) with P1753.tools=[tool1753 "f1753"]; parallel_tool_calls=Some false; tool_choice=Some P1753.None_choice })
   );
   let all1753 = List.rev !collected1753 in
   let slice1753 a1753 b1753 =
     List.filteri (fun i1753 _ -> i1753 >= a1753 && i1753 < b1753) all1753
   in
   check "D1753 1 consts rev"
     (slice1753 0 8 =
      [
        "/chat/completions|https://api.openai.com/v1|openai-chat";
        "{\"model\":\"1753@Model:1753;z=3506\",\"messages\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "1753.38";
        "-1.753";
        "1753000000000.0";
        "-350600000000000.0";
        "1753.35";
        "1.97626e-323" ])
   ;
   check "D1753 2 js float 6"
     (slice1753 8 16 =
      [
        "1.753e-307";
        "2.22507e-308";
        "175300";
        "1753.5";
        "1753000.0";
        "17530001753";
        "175300.0";
        "-0.1753" ])
   ;
   check "D1753 3 mj '2e'"
     (slice1753 16 24 =
      [
        "0.0";
        "0.0";
        "5";
        "1753";
        "0";
        "-1.753e+06";
        "1.753e-06";
        "2.71828" ])
   ;
   check "D1753 4 jom 5.49175313506175323"
     (slice1753 24 32 =
      [
        "nan";
        "-inf";
        "1753.18";
        "-1.75318e+23";
        "{\"bb1753\":1753,\"aa1753\":null}";
        "None";
        "None";
        "None" ])
   ;
   check "D1753 5 native header"
     (slice1753 32 40 =
      [
        "None";
        "None";
        "None";
        "None";
        "None";
        "\"deep1753\"";
        "opus1753";
        "opus1753" ])
   ;
   check "D1753 6 audio audio/xx-aac1753"
     (slice1753 40 48 =
      [
        "vnd.opus1753";
        "Opus1753";
        "opus";
        "opus";
        "ogg; codecs=1753";
        "audio1753";
        "";
        " " ])
   ;
   check "D1753 7 media"
     (slice1753 48 56 =
      [
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jxl1753;base64,enoxNzUz\"}}";
        "{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/bmp1753;base64,Qk0=\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"http://v1753\"}}";
        "{\"type\":\"video_url\",\"video_url\":{\"url\":\"data:video/mov1753;base64,enoxNzUz\"}}";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first";
        "Failure:OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first";
        "Failure:OpenAI Chat does not support media type text/csv1753";
        "Failure:OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first" ])
   ;
   check "D1753 8 media"
     (slice1753 56 64 =
      [
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"enoxNzUz\",\"format\":\"aac1753\"}}";
        "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"T2dn\",\"format\":\"opus1753\"}}";
        "\"a1753b1753\"";
        "[{\"type\":\"text\",\"text\":\"m1753\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/png;base64,eno=\"}}]";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://j\"}}]";
        "[]";
        "\"\"";
        "[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"after1753\"}]" ])
   ;
   check "D1753 9 luc"
     (slice1753 64 72 =
      [
        "[{\"type\":\"text\",\"text\":\"x1753\",\"cache_control\":{\"type\":\"ephemeral\"}}]";
        "[{\"type\":\"text\",\"text\":\"b1753\",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":\"1753\"}}]";
        "<system-update>\010&amp;1753;\010</system-update>";
        "<system-update>\010\"1753\" &amp; 'x'\010</system-update>";
        "<system-update>\010&amp;quot;1753&amp;quot;\010</system-update>";
        "{\"role\":\"system\",\"content\":\"\\r1753\"}";
        "{\"role\":\"user\",\"content\":\"\\t u1753 \\n\"}";
        "{\"role\":\"user\",\"content\":\"<system-update>\\n  \\n</system-update>\"}" ])
   ;
   check "D1753 10 wrap lower"
     (slice1753 72 80 =
      [
        "{\"role\":\"user\",\"content\":\"<system-update>\\nx1753\\n</system-update>\"}";
        "{\"role\":\"user\",\"content\":\"\"}";
        "{\"role\":\"user\",\"content\":\"h1753i1753\"}";
        "{\"role\":\"user\",\"content\":\"u1753\"}";
        "{\"role\":\"assistant\",\"content\":\"a1753\",\"reasoning_content\":\"r1753\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"\"}";
        "{\"role\":\"assistant\",\"content\":\"\",\"reasoning\":\"r1753\"}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1753\",\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"arguments\":\"[1753]\"}}]}" ])
   ;
   check "D1753 11 assistant"
     (slice1753 80 88 =
      [
        "{\"role\":\"assistant\",\"content\":\"t\",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"n1753\\\":\\\"v1753\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"17.53\"}},{\"id\":\"22\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"false\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":\\\"hi1753\\\"}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"f\",\"arguments\":\"{\\\"input\\\":null}\"}}]}";
        "{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"g\",\"arguments\":\"{\\\"input\\\":{}}\"}}]}";
        "{\"role\":\"assistant\",\"content\":\"t1753\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"x1753\",\"content\":\"r1753\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\" \",\"content\":\" \"}" ])
   ;
   check "D1753 12 toolcontent"
     (slice1753 88 96 =
      [
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"cap1753 tail\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"only1753\"}";
        "{\"role\":\"assistant\",\"content\":\"\"}";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat assistant messages only support text, reasoning, and tool-call content for now";
        "Failure:OpenAI Chat does not support effort updates";
        "{\"role\":\"system\",\"content\":[{\"type\":\"text\",\"text\":\"s1753\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":\"c1753\"}" ])
   ;
   check "D1753 13 cached"
     (slice1753 96 104 =
      [
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1753\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"a1753\",\"cache_control\":{\"type\":\"ephemeral\"}},{\"type\":\"text\",\"text\":\"b1753\"}]}";
        "{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"t1753\",\"cache_control\":{\"type\":\"ephemeral\"}}],\"reasoning_content\":\"r1753\"}";
        "{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":[{\"type\":\"text\",\"text\":\"r1753\",\"cache_control\":{\"type\":\"ephemeral\"}}]}";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"u1753\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]";
        "[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"a1753\\nb1753\"}]";
        "[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}}]}]";
        "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"<system-update>\\nx1753\\n</system-update>\",\"cache_control\":{\"type\":\"ephemeral\"}}]}" ])
   ;
   check "D1753 14 has tool"
     (slice1753 104 112 =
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
   check "D1753 15 contains"
     (slice1753 112 120 =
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
   check "D1753 16 detect"
     (slice1753 120 128 =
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
   check "D1753 17 explicit"
     (slice1753 128 136 =
      [
        "none";
        "none";
        "all";
        "a1753@1/0";
        "@0/3";
        "@0/2";
        "@1/2";
        "system:text" ])
   ;
   check "D1753 18 abstract"
     (slice1753 136 144 =
      [
        "user:text";
        "tool:tool-result";
        "assistant:text";
        "system:effort";
        "0/0";
        " tools:-";
        "1/1/1";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}" ])
   ;
   check "D1753 19 cache"
     (slice1753 144 152 =
      [
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"system\",\"content\":\"s\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"max_completion_tokens\":1753,\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"temperature\":1.753,\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"top_p\":1.753,\"frequency_penalty\":1.753,\"presence_penalty\":-1.753,\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"seed\":1753,\"stop\":[\"b1753\"],\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_effort\":\"low1753\",\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":true}" ])
   ;
   check "D1753 20 body opts"
     (slice1753 152 160 =
      [
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"prompt_cache_key\":\"k1753\",\"verbosity\":\"low1753\",\"service_tier\":\"default1753\",\"metadata\":{\"k1753\":\"v1753\"},\"safety_identifier\":\"s1753\"}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"auto\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"function\",\"function\":{\"name\":\"g1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"required\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "Failure:Tool choice names \"g1753\", which is not one of the request's tools" ])
   ;
   check "D1753 21 body tools"
     (slice1753 160 168 =
      [
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"\",\"description\":\"\",\"parameters\":null,\"strict\":false}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"description\":\"d\",\"parameters\":{}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"system\",\"content\":\"s1753\"},{\"role\":\"user\",\"content\":\"u1753\"},{\"role\":\"assistant\",\"content\":\"a1753\"},{\"role\":\"user\",\"content\":\"v1753\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\\n<system-update>\\nx1753\\n</system-update>\"},{\"role\":\"user\",\"content\":\"v1753\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"system\",\"content\":\"s1753\"},{\"role\":\"user\",\"content\":\"<system-update>\\nx1753\\n</system-update>\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"system\",\"content\":\"\"},{\"role\":\"system\",\"content\":\"s1753\"},{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1753 22 body msgs"
     (slice1753 168 176 =
      [
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"raw\",\"include_reasoning\":false,\"user\":\"u1753\"}";
        "{\"model\":\"gpt-oss-1753b\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"assistant\",\"content\":\"t1753\",\"reasoning\":\"r1753\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"reasoning_format\":\"parsed\"}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"r1753\"},{\"role\":\"user\",\"content\":\"u1753\"}],\"tools\":[],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "problem=unknown msg=m1753 status=None code=None body=None http=None retry=None cause=None";
        "problem=internal msg= status=Some 1753 code=None body=None http=None retry=None cause=None";
        "problem=rate-limit msg=Rate limit exceeded1753 status=None code=None body=None http=None retry=None cause=None";
        "problem=quota msg=insufficient quota1753 status=Some 402 code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1753 23 classify"
     (slice1753 176 184 =
      [
        "problem=internal msg=m status=Some 1753 code=Some invalid api key1753 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1753 code=Some model not found1753 body=None http=None retry=None cause=None";
        "problem=internal msg=m status=Some 1753 code=None body=None http=None retry=Some 1753 cause=None";
        "problem=internal msg=m status=Some 1753 code=None body=None http=https://api.openai.com/v1753/1753/retry-after=1753 retry=None cause=None";
        "problem=internal msg=Context length exceeded1753 status=Some 1753 code=None body=None http=None retry=None cause=None";
        "problem=unknown msg=m1753 status=Some 1753 code=None body=None http=https://c1753/1753/ retry=None cause=None";
        "problem=internal msg=m1753b status=Some 1753 code=None body=None http=https://d1753/-1753/z1753=w retry=None cause=None";
        "true" ])
   ;
   check "D1753 24 http ci"
     (slice1753 184 192 =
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
   check "D1753 25 finish eos"
     (slice1753 192 200 =
      [
        "unknown";
        "unknown";
        "unknown";
        "unknown";
        "Some 1770.53";
        "Some 0.";
        "None";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=None src=-" ])
   ;
   check "D1753 26 usage"
     (slice1753 200 208 =
      [
        "in=Some 1753. out=Some 1753. nonc=Some 1753. cr=None cw=None rs=None tot=Some 3506. cost=None src=-";
        "in=Some 1753. out=None nonc=Some 0. cr=Some 1753. cw=None rs=None tot=Some 1753. cost=None src=-";
        "in=None out=Some 1753. nonc=None cr=None cw=None rs=Some 1753. tot=Some 1753. cost=None src=-";
        "in=Some 1753.9 out=None nonc=Some 1753.9 cr=None cw=None rs=None tot=Some 1753.9 cost=None src=-";
        "in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 1.753 src=provider";
        "reasoning_content=r1753";
        "reasoning=r1753";
        "reasoning=r1753" ])
   ;
   check "D1753 27 reasoning"
     (slice1753 208 216 =
      [
        "None";
        "Some T1753";
        "None";
        "None";
        "None";
        "Ok[2] Tool_input_start e1753 g1753 | Tool_input_delta e1753 g1753 {} ;; Ok[3] Tool_input_end e1753 g1753 | Tool_call e1753 g1753 {} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 no1753 ;; Ok[2] Text_end text-0 | Finish content-filter raw=content_filter usage=None ;; finish: Ok[1] Finish content-filter raw=content_filter usage=None" ])
   ;
   check "D1753 28 step"
     (slice1753 216 224 =
      [
        "Error problem=unknown msg=boom1753 status=None code=Some c1753 body=Some {\"error\":{\"message\":\"boom1753\",\"code\":\"c1753\"}} http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[2] Text_start text-0 | Text_delta text-0 a1753 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Ok[2] Text_start text-0 | Text_delta text-0 a ;; Ok[2] Text_end text-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[0]  ;; Ok[1] Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[4] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1753 | Text_start text-0 | Text_delta text-0 a1753 ;; Ok[3] Reasoning_end reasoning-0 | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[0]  ;; Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1753 ;; Ok[0]  ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 3506. cost=None src=- ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=Some 3506. cost=None src=-" ])
   ;
   check "D1753 29 step usage"
     (slice1753 224 232 =
      [
        "Ok[3] Raw {\"choices\":[{\"delta\":{\"content\":\"a1753\"},\"finish_reason\":\"stop\"}]} | Text_start text-0 | Text_delta text-0 a1753 ;; Ok[3] Raw \"[DONE]\" | Text_end text-0 | Finish stop raw=stop usage=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "Ok[2] Reasoning_start reasoning-0 | Reasoning_delta reasoning-0 r1753 ;; Ok[2] Reasoning_end reasoning-0 | Finish length raw=length usage=None ;; finish: Ok[1] Finish length raw=length usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 x1753 ;; Ok[2] Text_end text-0 | Finish unknown raw=eos1753 usage=None ;; finish: Ok[1] Finish unknown raw=eos1753 usage=None";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1753 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 17.53 src=provider ;; finish: Ok[1] Finish stop raw=stop usage=in=None out=None nonc=None cr=None cw=None rs=None tot=None cost=Some 17.53 src=provider";
        "Ok[2] Tool_input_start d1753 g1753 | Tool_input_delta d1753 g1753 {\"y\":1753} ;; Ok[3] Tool_input_end d1753 g1753 | Tool_call d1753 g1753 {\"y\":1753} pe=- nat=- | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None ;; Ok[0]  ;; Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[3] Tool_input_start c1753 f1753 | Tool_input_delta c1753 f1753 {} | Tool_input_delta c1753 f1753 {} ;; Ok[3] Tool_input_end c1753 f1753 | Tool_input_error c1753 f1753 raw={}{} | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None" ])
   ;
   check "D1753 30 step tools"
     (slice1753 232 240 =
      [
        "Ok[0]  ;; Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None ;; finish: Error problem=invalid-output msg=OpenAI Chat tool call delta is missing id or name status=None code=None body=None http=None retry=None cause=None";
        "Ok[2] Tool_input_start c1753 f1753 | Tool_input_delta c1753 f1753 not json1753 ;; Ok[3] Tool_input_end c1753 f1753 | Tool_input_error c1753 f1753 raw=not json1753 | Finish tool-calls raw=tool_calls usage=None ;; finish: Ok[1] Finish tool-calls raw=tool_calls usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1753 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 b1753 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=Invalid openai-chat stream event status=None code=None body=None http=None retry=None cause=None";
        "Error problem=incomplete-stream msg=OpenAI Chat stream ended without finish_reason status=None code=None body=None http=None retry=None cause=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1753 | Text_end text-0 | Finish length raw=length usage=None";
        "Error problem=unknown msg=boom1753 status=None code=None body=Some {\"error\":{\"message\":\"boom1753\"}} http=None retry=None cause=None" ])
   ;
   check "D1753 31 sse"
     (slice1753 240 248 =
      [
        "Ok[4] Text_start text-0 | Text_delta text-0 a1753 | Text_end text-0 | Finish stop raw=stop usage=None";
        "Ok[4] Text_start text-0 | Text_delta text-0 a1753 | Text_end text-0 | Finish stop raw=stop usage=None";
        "f1753";
        "f1753,g1753";
        "";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1753\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"g1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}},{\"type\":\"custom\",\"custom\":{\"name\":\"f1753\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"custom\",\"custom\":{\"name\":\"f1753\",\"input\":\"hi1753\"}}]}],\"tools\":[{\"type\":\"custom\",\"custom\":{\"name\":\"f1753\",\"description\":\"d\",\"format\":{\"type\":\"text\"}}}],\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false}" ])
   ;
   check "D1753 32 tail"
     (slice1753 248 256 =
      [
        "{\"model\":\"org1753/m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"stream\":true,\"stream_options\":{\"include_usage\":true}}";
        "[[1753],null,\"y1753\"]";
        "Ok[2] Text_start text-0 | Text_delta text-0 a1753 ;; Ok[2] Text_end text-0 | Finish stop raw=stop usage=None ;; Error problem=unknown msg=late1753 status=None code=None body=Some {\"error\":{\"message\":\"late1753\"}} http=None retry=None cause=None ;; finish: Ok[1] Finish stop raw=stop usage=None";
        "in=Some 3506. out=None nonc=Some 3506. cr=None cw=None rs=None tot=Some 3506. cost=Some 1.753 src=provider";
        "unknown";
        "ogg; codecs=opus1753";
        "{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"http://i\"}},{\"type\":\"text\",\"text\":\"cap1753\"}]}";
        "{\"model\":\"m1753\",\"messages\":[{\"role\":\"user\",\"content\":\"u\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"f1753\",\"description\":\"d\",\"parameters\":{},\"strict\":false}}],\"tool_choice\":\"none\",\"stream\":true,\"stream_options\":{\"include_usage\":true},\"store\":false,\"parallel_tool_calls\":false}" ]))
  ;
  print_endline "test_serve_slice_c ok"
