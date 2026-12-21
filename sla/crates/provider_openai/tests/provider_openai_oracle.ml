(* Differential oracle: drives the real lib/provider_openai.ml
   (+ real json/mime/stream/ai_tool_stream/ai_freeform) over
   verbatim-extraction stubs (message/turn/ai_core) and the
   scripted provider_error face. Prints the same lines as the
   SLA harness. *)
module P = Provider_openai
module M = Message

let out s = print_endline s
let b01 b = if b then "1" else "0"
let opt_s = function Some s -> s | None -> "-"
let opt_b = function Some b -> b01 b | None -> "-"
let opt_i = function Some i -> string_of_int i | None -> "-"
let json_s j = P.json_to_string j
let opt_json = function Some j -> json_s j | None -> "-"
let opt_f = function
  | Some f -> json_s (M.Float f)
  | None -> "-"

let err_s (e : P.error) =
  Printf.sprintf "err msg=%s problem=%s status=%s code=%s retry=%s body=%s http=%s cause=%s"
    e.message e.problem (opt_i e.status) (opt_s e.code)
    (opt_i e.retry_after_ms) (opt_s e.body)
    (match e.http with
     | None -> "-"
     | Some h ->
         Printf.sprintf "%s|%d|%s" h.url h.status
           (String.concat "," (List.map (fun (k, v) -> k ^ "=" ^ v) h.headers)))
    (opt_s e.cause)

let native_s = function
  | None -> "-"
  | Some fields -> json_s (M.Object fields)

let usage_s (u : Turn.usage) =
  Printf.sprintf
    "usage ctx=%s in=%s out=%s noncached=%s cacheread=%s cachewrite=%s reasoning=%s total=%s cost=%s source=%s"
    (opt_f u.contextTokens) (opt_f u.inputTokens) (opt_f u.outputTokens)
    (opt_f u.nonCachedInputTokens) (opt_f u.cacheReadInputTokens)
    (opt_f u.cacheWriteInputTokens) (opt_f u.reasoningTokens)
    (opt_f u.totalTokens) (opt_f u.cost_usd) (opt_s u.cost_source)

let finish_s (f : Turn.finish_details) =
  Printf.sprintf "finish reason=%s detail=%s raw=%s"
    (Turn.finish_reason_to_string f.reason) (opt_s f.detail) (opt_s f.raw)

let event_s = function
  | Turn.Text_start r ->
      Printf.sprintf "text-start id=%s native=%s" r.id (native_s r.native)
  | Turn.Text_delta r ->
      Printf.sprintf "text-delta id=%s text=%s native=%s" r.id
        (json_s (M.String r.text)) (native_s r.native)
  | Turn.Text_end r ->
      Printf.sprintf "text-end id=%s text=%s native=%s" r.id
        (match r.text with Some t -> json_s (M.String t) | None -> "-")
        (native_s r.native)
  | Turn.Reasoning_start r ->
      Printf.sprintf "reasoning-start id=%s native=%s" r.id (native_s r.native)
  | Turn.Reasoning_delta r ->
      Printf.sprintf "reasoning-delta id=%s text=%s native=%s" r.id
        (json_s (M.String r.text)) (native_s r.native)
  | Turn.Reasoning_end r ->
      Printf.sprintf "reasoning-end id=%s text=%s native=%s" r.id
        (match r.text with Some t -> json_s (M.String t) | None -> "-")
        (native_s r.native)
  | Turn.Tool_input_start r ->
      Printf.sprintf "tool-input-start id=%s name=%s ns=%s pe=%s native=%s"
        r.id r.name (opt_s r.namespace) (opt_b r.providerExecuted)
        (native_s r.native)
  | Turn.Tool_input_delta r ->
      Printf.sprintf "tool-input-delta id=%s name=%s ns=%s text=%s" r.id r.name
        (opt_s r.namespace) (json_s (M.String r.text))
  | Turn.Tool_input_end r ->
      Printf.sprintf "tool-input-end id=%s name=%s ns=%s native=%s" r.id r.name
        (opt_s r.namespace) (native_s r.native)
  | Turn.Tool_input_error r ->
      Printf.sprintf "tool-input-error id=%s name=%s ns=%s raw=%s" r.id r.name
        (opt_s r.namespace) (json_s (M.String r.raw))
  | Turn.Tool_call r ->
      Printf.sprintf "tool-call id=%s name=%s ns=%s input=%s pe=%s native=%s"
        r.id r.name (opt_s r.namespace) (json_s r.input)
        (opt_b r.providerExecuted) (native_s r.native)
  | Turn.Finish r ->
      Printf.sprintf "finish-event %s usage=%s native=%s" (finish_s r.finish)
        (match r.usage with Some u -> usage_s u | None -> "-")
        (native_s r.native)
  | Turn.Raw j -> Printf.sprintf "raw %s" (json_s j)
  | _ -> "other-event"

let events_result_s label = function
  | Ok events ->
      out (label ^ " ok " ^ string_of_int (List.length events));
      List.iter (fun e -> out (label ^ " ev " ^ event_s e)) events
  | Error e -> out (label ^ " " ^ err_s e)

let raised_s label f =
  match (try Ok (f ()) with Failure msg -> Error msg) with
  | Ok j -> out (label ^ " ok " ^ json_s j)
  | Error msg -> out (label ^ " raised " ^ json_s (M.String msg))

let obj fields = M.Object fields
let str s = M.String s

let schema =
  obj
    [
      ("type", str "object");
      ( "properties",
        obj
          [
            ("input", obj [ ("type", str "string") ]);
            ("timeout", obj [ ("type", str "integer") ]);
          ] );
      ("required", M.Array [ str "input" ]);
    ]

let plain_tool =
  P.make_tool ~name:"search" ~description:"Search things"
    ~input_schema:schema ()

let freeform_tool =
  P.make_tool ~name:"patch" ~description:"Apply patch" ~input_schema:schema
    ~freeform:(Ai_freeform.Text None) ()

let lark_tool =
  P.make_tool ~name:"grammar" ~description:"Grammar tool"
    ~input_schema:schema
    ~freeform:(Ai_freeform.Lark { grammar = "start: /.+/"; field = None })
    ()

let asset source media_type : Ai_core.Media.asset = { source; media_type }

let bytes_asset data media_type =
  asset (Ai_core.Media.Bytes { data; media_type }) media_type

let b64_asset data media_type =
  asset (Ai_core.Media.Base64 { data; media_type }) media_type

let url_asset url media_type =
  asset
    (Ai_core.Media.Url { url; media_type = Some media_type; expires_at = None })
    media_type

let ref_asset provider id media_type =
  asset
    (Ai_core.Media.Ref { provider; id; media_type = Some media_type })
    media_type

let media_part a filename : P.part =
  Ai_core.Content_part.Media { asset = a; filename; native = None }

let text_part t : P.part = Ai_core.Content_part.Text t

let assistant ?(text = "") ?reasoning ?(reasoning_parts = [])
    ?(tool_calls = []) () : P.message =
  P.Assistant { text; reasoning; reasoning_parts; tool_calls }

let call ?native id name input : P.tool_call = { id; name; input; native }

let req ?(provider = "openai") ?(base_url = "") ?(model = "gpt-test") messages
    : P.request =
  { (P.default_request ~provider ~model messages) with base_url }

let body_s label request = raised_s label (fun () -> P.body request)

let () =
  out "== consts";
  out ("adapter=" ^ P.adapter);
  out ("default_base_url=" ^ P.default_base_url);
  out ("path=" ^ P.path);
  out "== json_to_string";
  List.iter
    (fun (label, j) -> out (label ^ " " ^ json_s j))
    [
      ("null", M.Null);
      ("true", M.Bool true);
      ("false", M.Bool false);
      ("int", M.Int (-42));
      ("float-int", M.Float 3.0);
      ("float-negzero", M.Float (-0.0));
      ("float-frac", M.Float 0.1);
      ("float-big", M.Float 1e21);
      ("float-small", M.Float 1.5e-7);
      ("float-g", M.Float 123456.789);
      ("string-esc", str "a\"b\\c\nd\re\tf\bg\012h\001i");
      ("array", M.Array [ M.Int 1; str "x"; M.Null ]);
      ("object", obj [ ("a", M.Int 1); ("b", M.Array []) ]);
      ("nested", obj [ ("x", obj [ ("y", M.Float 2.5) ]) ]);
    ];
  out "== fields";
  let sample =
    obj
      [
        ("s", str "v");
        ("i", M.Int 7);
        ("f", M.Float 2.9);
        ("n", M.Null);
        ("s", str "second");
      ]
  in
  out ("field-s " ^ opt_json (P.field "s" sample));
  out ("field-missing " ^ opt_json (P.field "zz" sample));
  out ("field-nonobj " ^ opt_json (P.field "s" (M.Array [])));
  out ("string_field " ^ opt_s (P.string_field "s" sample));
  out ("string_field-int " ^ opt_s (P.string_field "i" sample));
  out ("float_field-i " ^ opt_f (P.float_field "i" sample));
  out ("float_field-f " ^ opt_f (P.float_field "f" sample));
  out ("float_field-s " ^ opt_f (P.float_field "s" sample));
  out ("int_field-i " ^ opt_i (P.int_field "i" sample));
  out ("int_field-f " ^ opt_i (P.int_field "f" sample));
  out ("int_field-negfloat "
       ^ opt_i (P.int_field "f" (obj [ ("f", M.Float (-2.9)) ])));
  out "== json convert";
  List.iter
    (fun (label, j) ->
      out (label ^ " of-message " ^ Json.to_string (P.json_of_message j));
      out (label ^ " roundtrip " ^ json_s (P.message_of_json (P.json_of_message j))))
    [
      ("null", M.Null);
      ("bool", M.Bool true);
      ("int", M.Int 12);
      ("float", M.Float 2.5);
      ("float-int", M.Float 4.0);
      ("string", str "hi");
      ("array", M.Array [ M.Int 1; str "a" ]);
      ("object", obj [ ("k", M.Float 0.25) ]);
    ];
  List.iter
    (fun (label, text) ->
      match Json.parse text with
      | Ok j -> out (label ^ " message-of " ^ json_s (P.message_of_json j))
      | Error e -> out (label ^ " parse-error"))
    [
      ("num-int", "42");
      ("num-float", "4.25");
      ("num-exp", "1e3");
      ("num-neg", "-7");
      ("num-bad", "\"x\"");
    ];
  out "== native_header";
  out ("none "
       ^ (match P.native_header None with
          | Some j -> Json.to_string j
          | None -> "-"));
  out ("empty "
       ^ (match P.native_header (Some []) with
          | Some j -> Json.to_string j
          | None -> "-"));
  out ("found "
       ^ (match
            P.native_header
              (Some
                 [
                   ("openai", obj [ ("itemId", str "i1") ]);
                   ("other", obj [ ("header", str "// @options: {}") ]);
                 ])
          with
          | Some j -> Json.to_string j
          | None -> "-"));
  out ("nonstring "
       ^ (match
            P.native_header (Some [ ("openai", obj [ ("header", M.Int 3) ]) ])
          with
          | Some j -> Json.to_string j
          | None -> "-"));
  out "== custom_tools";
  let customs_s label tools formats =
    let customs = P.custom_tools tools formats in
    out (label ^ " count " ^ string_of_int (List.length customs));
    List.iter
      (fun (name, (c : Ai_freeform.custom)) ->
        out (label ^ " custom " ^ name ^ " field=" ^ c.field))
      customs
  in
  customs_s "plain" [ plain_tool ] [ "text" ];
  customs_s "freeform-text" [ freeform_tool ] [ "text" ];
  customs_s "freeform-nofmt" [ freeform_tool ] [];
  customs_s "lark" [ lark_tool ] [ "lark" ];
  customs_s "lark-text-only" [ lark_tool ] [ "text" ];
  customs_s "both" [ plain_tool; freeform_tool; lark_tool ] [ "text"; "lark" ]
  ;
  out "== audio_format";
  List.iter
    (fun mt -> out ("audio " ^ mt ^ " -> " ^ P.audio_format mt))
    [
      "audio/mpeg"; "audio/wave"; "audio/vnd.wave"; "audio/x-wav";
      "audio/mp3"; "audio/ogg"; "mpeg"; "a/b/c"; "audio/x-mpeg";
    ];
  out "== lower_media";
  raised_s "media-audio-bytes" (fun () ->
      P.lower_media_part (bytes_asset "hello" "audio/mpeg") None);
  raised_s "media-audio-b64" (fun () ->
      P.lower_media_part (b64_asset "aGVsbG8=" "audio/wav; codecs=1") None);
  raised_s "media-audio-url" (fun () ->
      P.lower_media_part (url_asset "https://x/a.mp3" "audio/mpeg") None);
  raised_s "media-pdf-bytes" (fun () ->
      P.lower_media_part (bytes_asset "%PDF" "application/pdf") (Some "doc.pdf"));
  raised_s "media-pdf-default-name" (fun () ->
      P.lower_media_part (b64_asset "JVBERg==" "application/pdf") None);
  raised_s "media-pdf-ref" (fun () ->
      P.lower_media_part (ref_asset "p" "id1" "application/pdf") None);
  raised_s "media-video-url" (fun () ->
      P.lower_media_part (url_asset "https://x/v.mp4" "video/mp4") None);
  raised_s "media-video-bytes" (fun () ->
      P.lower_media_part (bytes_asset "vid" "video/mp4") None);
  raised_s "media-video-ref" (fun () ->
      P.lower_media_part (ref_asset "p" "id2" "video/mp4") None);
  raised_s "media-image-url" (fun () ->
      P.lower_media_part (url_asset "https://x/i.png" "image/png") None);
  raised_s "media-image-b64" (fun () ->
      P.lower_media_part (b64_asset "aVBORw==" "image/png") None);
  raised_s "media-image-ref" (fun () ->
      P.lower_media_part (ref_asset "p" "id3" "image/png") None);
  raised_s "media-unsupported" (fun () ->
      P.lower_media_part (bytes_asset "x" "text/plain") None);
  raised_s "media-case" (fun () ->
      P.lower_media_part (bytes_asset "hello" "Audio/MPEG") None);
  out "== lower_user_content";
  raised_s "user-text-only" (fun () ->
      P.lower_user_content None [ text_part "a"; text_part "b" ]);
  raised_s "user-empty" (fun () -> P.lower_user_content None []);
  raised_s "user-marker" (fun () ->
      P.lower_user_content
        (Some (obj [ ("type", str "ephemeral") ]))
        [ text_part "a"; text_part "b" ]);
  raised_s "user-media" (fun () ->
      P.lower_user_content None
        [
          text_part "look";
          media_part (url_asset "https://x/i.png" "image/png") None;
          text_part "end";
        ]);
  raised_s "user-media-marker" (fun () ->
      P.lower_user_content
        (Some (obj [ ("type", str "ephemeral"); ("ttl", str "1h") ]))
        [
          media_part (url_asset "https://x/i.png" "image/png") None;
          text_part "after";
        ]);
  out "== wrap_system_update";
  out ("wrap " ^ json_s (str (P.wrap_system_update "a<b>&c\"d")));
  out ("wrap-empty " ^ json_s (str (P.wrap_system_update "")));
  out "== lower_message";
  let lower_s label ?custom ?groq message =
    raised_s label (fun () -> P.lower_message ?custom ?groq message)
  in
  lower_s "lm-system" (P.System "sys");
  lower_s "lm-system-update" (P.System_update "upd <x>");
  lower_s "lm-user" (P.User "hi");
  lower_s "lm-assistant" (assistant ~text:"answer" ());
  lower_s "lm-assistant-reasoning" (assistant ~text:"a" ~reasoning:"think" ());
  lower_s "lm-assistant-reasoning-groq" ~groq:true
    (assistant ~text:"a" ~reasoning:"think" ());
  lower_s "lm-assistant-tools"
    (assistant
       ~tool_calls:[ call "c1" "search" (obj [ ("input", str "q") ]) ]
       ());
  lower_s "lm-assistant-text-tools"
    (assistant ~text:"calling"
       ~tool_calls:
         [
           call "c1" "search" (obj [ ("input", str "q"); ("timeout", M.Int 5) ]);
           call "c2" "search" (obj []);
         ]
       ());
  let customs = P.custom_tools [ freeform_tool ] [ "text" ] in
  lower_s "lm-assistant-custom" ~custom:customs
    (assistant
       ~tool_calls:
         [ call "c9" "patch" (obj [ ("input", str "raw text"); ("timeout", M.Int 3) ]) ]
       ());
  lower_s "lm-assistant-custom-native" ~custom:customs
    (assistant
       ~tool_calls:
         [
           call
             ~native:[ ("openai", obj [ ("header", str "// @options: {\"timeout\":9}") ]) ]
             "c9" "patch" (obj [ ("input", str "raw") ]);
         ]
       ());
  lower_s "lm-user-content"
    (P.User_content [ text_part "a"; text_part "b" ]);
  lower_s "lm-assistant-content"
    (P.Assistant_content [ text_part "a"; text_part "b" ]);
  lower_s "lm-assistant-content-media"
    (P.Assistant_content
       [ media_part (url_asset "https://x/i.png" "image/png") None ]);
  lower_s "lm-compaction"
    (P.Assistant_compaction
       { provider = "openai"; id = Some "i"; encrypted = Some "e"; text = None });
  lower_s "lm-effort" (P.Effort_update (Some "high"));
  lower_s "lm-tool-result" (P.Tool_result { id = "c1"; content = "done" });
  lower_s "lm-tool-result-content"
    (P.Tool_result_content
       {
         id = "c1";
         content =
           [
             text_part "line1";
             media_part (url_asset "https://x/i.png" "image/png") None;
             text_part "line2";
           ];
       });
  out "== lower_message_cached";
  let marker = Some (obj [ ("type", str "ephemeral") ]) in
  let cached_s label ?custom ?groq marker message =
    raised_s label (fun () ->
        P.lower_message_cached ?custom ?groq marker message)
  in
  cached_s "lmc-system" marker (P.System "sys");
  cached_s "lmc-system-none" None (P.System "sys");
  cached_s "lmc-update" marker (P.System_update "u");
  cached_s "lmc-user" marker (P.User "hi");
  cached_s "lmc-assistant-empty-tools" marker
    (assistant ~tool_calls:[ call "c1" "search" (obj []) ] ());
  cached_s "lmc-assistant-empty-tools-none" None
    (assistant ~tool_calls:[ call "c1" "search" (obj []) ] ());
  cached_s "lmc-assistant-text" marker (assistant ~text:"a" ~reasoning:"r" ());
  cached_s "lmc-user-content" marker
    (P.User_content [ text_part "a"; text_part "b" ]);
  cached_s "lmc-assistant-content" marker
    (P.Assistant_content [ text_part "a" ]);
  cached_s "lmc-tool-result" marker (P.Tool_result { id = "c1"; content = "done" });
  cached_s "lmc-tool-result-content" marker
    (P.Tool_result_content
       { id = "c1"; content = [ text_part "t1"; text_part "t2" ] });
  cached_s "lmc-tool-result-content-none" None
    (P.Tool_result_content { id = "c1"; content = [ text_part "t1" ] });
  out "== lower_messages_cached";
  let messages_s label ?custom ?groq marker message =
    match
      (try Ok (P.lower_messages_cached ?custom ?groq marker message)
       with Failure msg -> Error msg)
    with
    | Ok items ->
        out (label ^ " ok " ^ string_of_int (List.length items));
        List.iter (fun j -> out (label ^ " item " ^ json_s j)) items
    | Error msg -> out (label ^ " raised " ^ json_s (str msg))
  in
  messages_s "lms-user" None (P.User "hi");
  messages_s "lms-tool-media" None
    (P.Tool_result_content
       {
         id = "c1";
         content =
           [
             text_part "see";
             media_part (url_asset "https://x/i.png" "image/png") None;
           ];
       });
  messages_s "lms-tool-text-only" marker
    (P.Tool_result_content { id = "c1"; content = [ text_part "see" ] });
  out "== has_tool_history";
  out ("hist-none " ^ b01 (P.has_tool_history [ P.User "hi" ]));
  out ("hist-result "
       ^ b01 (P.has_tool_history [ P.Tool_result { id = "c"; content = "x" } ]));
  out ("hist-calls "
       ^ b01
           (P.has_tool_history
              [ assistant ~tool_calls:[ call "c" "search" (obj []) ] () ]));
  out ("hist-assistant "
       ^ b01 (P.has_tool_history [ assistant ~text:"a" () ]))
  ;
  out "== detect";
  List.iter
    (fun (provider, base_url) ->
      let r = req ~provider ~base_url [ P.User "hi" ] in
      out
        (Printf.sprintf "detect %s|%s max=%s store=%s strict=%s" provider
           base_url (P.max_tokens_field r) (b01 (P.supports_store r))
           (b01 (P.supports_strict_mode r))))
    [
      ("openai", "");
      ("openai", "https://api.openai.com/v1");
      ("azure", "");
      ("custom", "https://x.openai.azure.com/v1");
      ("custom", "https://x.cognitiveservices.azure.com/");
      ("deepseek", "");
      ("custom", "https://api.deepseek.com/v1");
      ("moonshotai", "");
      ("moonshotai-cn", "");
      ("togetherai", "");
      ("together", "");
      ("zai", "");
      ("zhipuai-coding-plan", "");
      ("nvidia", "");
      ("cerebras", "");
      ("chutes", "");
      ("cloudflare-ai-gateway", "");
      ("cloudflare-workers-ai", "");
      ("cohere", "");
      ("alibaba", "");
      ("custom", "https://dashscope.aliyuncs.com/v1");
      ("custom", "https://maas.aliyuncs.com/v1");
      ("custom", "https://api.moonshot.cn/v1");
      ("custom", "https://api.together.xyz/v1");
      ("custom", "https://gateway.ai.cloudflare.com/v1");
      ("custom", "https://integrate.api.nvidia.com/v1");
      ("custom", "https://api.z.ai/v1");
      ("custom", "https://api.cohere.ai/v1");
      ("custom", "https://open.bigmodel.cn/v1");
      ("custom", "https://api.cloudflare.com/v1");
      ("DEEPSEEK", "HTTPS://API.DEEPSEEK.COM/V1");
      ("unknown", "https://example.com/v1");
    ];
  out "== explicit_of_request";
  let explicit_s = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets { targets; max_breakpoints } ->
        "targets:" ^ String.concat "," targets ^ ":"
        ^ opt_i max_breakpoints
  in
  List.iter
    (fun (label, r) -> out (label ^ " " ^ explicit_s (P.explicit_of_request r)))
    [
      ("exp-openai", req [ P.User "hi" ]);
      ("exp-digitalocean", req ~provider:"digitalocean" [ P.User "hi" ]);
      ( "exp-do-url",
        req ~provider:"custom" ~base_url:"https://inference.do-ai.run/v1"
          [ P.User "hi" ] );
      ( "exp-openrouter-anthropic",
        req ~provider:"openrouter" ~model:"anthropic/claude" [ P.User "hi" ] );
      ( "exp-openrouter-qwen",
        req ~provider:"openrouter" ~model:"qwen/qwen3" [ P.User "hi" ] );
      ( "exp-openrouter-alibaba-qwen",
        req ~provider:"custom" ~base_url:"https://openrouter.ai/api"
          ~model:"alibaba/qwen3" [ P.User "hi" ] );
      ( "exp-openrouter-tilde",
        req ~provider:"openrouter" ~model:"~anthropic/claude" [ P.User "hi" ] );
      ( "exp-openrouter-other",
        req ~provider:"openrouter" ~model:"openai/gpt" [ P.User "hi" ] );
      ("exp-alibaba-qwen", req ~provider:"alibaba" ~model:"Qwen3-Max" [ P.User "hi" ]);
      ("exp-alibaba-other", req ~provider:"alibaba" ~model:"deepseek" [ P.User "hi" ]);
      ( "exp-explicit-override",
        {
          (req [ P.User "hi" ]) with
          cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
        } );
    ];
  out "== cache placement/markers";
  let hint ttl : Ai_core.Cache_policy.hint = { ttl } in
  let manual_s (m : Ai_core.Cache_policy.manual) =
    let ih hints =
      String.concat ","
        (List.map
           (fun (i, (h : Ai_core.Cache_policy.hint)) ->
             string_of_int i ^ ":" ^ opt_s h.ttl)
           hints)
    in
    Printf.sprintf "manual tools=[%s] system=[%s] messages=[%s]" (ih m.tool_hints)
      (ih m.system_hints)
      (String.concat ","
         (List.map
            (fun ((i, p), (h : Ai_core.Cache_policy.hint)) ->
              Printf.sprintf "%d.%d:%s" i p (opt_s h.ttl))
            m.message_hints))
  in
  let markers_s label r =
    let message_markers, tool_markers = P.cache_markers r in
    out (label ^ " placement " ^ manual_s (P.cache_placement r));
    out
      (label ^ " message-markers "
       ^ String.concat ","
           (List.map
              (fun (i, m) -> string_of_int i ^ "=" ^ opt_json m)
              message_markers));
    out
      (label ^ " tool-markers "
       ^ String.concat "," (List.map opt_json tool_markers))
  in
  markers_s "cache-none" (req [ P.System "sys"; P.User "hi" ]);
  markers_s "cache-all"
    {
      (req [ P.System "sys"; P.User "hi"; assistant ~text:"a" (); P.User "again" ])
      with
      tools = [ plain_tool ];
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "cache-manual"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool; freeform_tool ];
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
      cache_manual =
        {
          tool_hints = [ (0, hint (Some "1h")) ];
          system_hints = [ (0, hint None) ];
          message_hints = [ ((1, 0), hint (Some "5m")) ];
        };
    };
  markers_s "cache-policy-none"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool ];
      cache = Some Ai_core.Cache_policy.None_policy;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "cache-policy-object"
    {
      (req [ P.System "sys"; P.User "hi"; P.User "again" ]) with
      tools = [ plain_tool ];
      cache =
        Some
          (Ai_core.Cache_policy.Object
             {
               tools = Some false;
               system = None;
               messages = Some (Some Ai_core.Cache_policy.Latest_user_message);
               ttl = Some "1h";
             });
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "cache-writer-off"
    {
      (req [ P.User "hi" ]) with
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
      cache_marker_writer = Some false;
    };
  markers_s "cache-writer-on-none"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      cache_marker_writer = Some true;
    };
  markers_s "cache-qwen"
    {
      (req ~provider:"alibaba" ~model:"qwen3"
         [ P.System "sys"; P.User "hi" ])
      with
      tools = [ plain_tool ];
    };
  markers_s "cache-budget"
    {
      (req
         [
           P.System "s1";
           P.System "s2";
           P.User "u1";
           assistant ~text:"a1" ();
           P.User "u2";
           assistant ~text:"a2" ();
           P.User "u3";
         ])
      with
      tools = [ plain_tool; freeform_tool; lark_tool ];
      cache =
        Some
          (Ai_core.Cache_policy.Object
             {
               tools = None;
               system = None;
               messages = Some (Some (Ai_core.Cache_policy.Tail 5));
               ttl = None;
             });
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    }
  ;
  out "== body";
  body_s "body-basic" (req [ P.System "sys"; P.User "hi" ]);
  body_s "body-no-stream-usage"
    { (req [ P.User "hi" ]) with stream_usage = false };
  body_s "body-tools"
    { (req [ P.User "hi" ]) with tools = [ plain_tool ] };
  body_s "body-tools-nostrict"
    {
      (req ~provider:"moonshotai" [ P.User "hi" ]) with
      tools = [ plain_tool ];
    };
  body_s "body-tools-empty-history"
    (req [ P.Tool_result { id = "c1"; content = "done" } ]);
  body_s "body-freeform"
    {
      (req [ P.User "hi" ]) with
      tools = [ freeform_tool; lark_tool ];
      freeform_formats = [ "text"; "lark" ];
    };
  body_s "body-freeform-nofmt"
    { (req [ P.User "hi" ]) with tools = [ freeform_tool ] };
  List.iter
    (fun (label, choice) ->
      body_s label
        {
          (req [ P.User "hi" ]) with
          tools = [ plain_tool; freeform_tool ];
          freeform_formats = [ "text" ];
          tool_choice = Some choice;
        })
    [
      ("body-choice-auto", P.Auto);
      ("body-choice-none", P.None_choice);
      ("body-choice-required", P.Required);
      ("body-choice-function", P.Function "search");
      ("body-choice-custom", P.Function "patch");
      ("body-choice-missing", P.Function "nope");
      ("body-choice-quote", P.Function "no\"pe\n");
    ];
  body_s "body-choice-no-tools"
    { (req [ P.User "hi" ]) with tool_choice = Some P.Auto };
  body_s "body-options"
    {
      (req [ P.User "hi" ]) with
      max_tokens = Some 100;
      temperature = Some 0.7;
      top_p = Some 0.9;
      frequency_penalty = Some 0.1;
      presence_penalty = Some (-0.2);
      seed = Some 42;
      stop = Some [ "END"; "STOP" ];
      reasoning_effort = Some "high";
      store = Some true;
      prompt_cache_key = Some "key1";
      service_tier = Some "flex";
      verbosity = Some "low";
      metadata = Some [ ("a", "1"); ("b", "2") ];
      safety_identifier = Some "user-1";
      tools = [ plain_tool ];
      parallel_tool_calls = Some false;
    };
  body_s "body-store-unsupported"
    {
      (req ~provider:"custom" ~base_url:"https://example.com" [ P.User "hi" ])
      with
      store = Some true;
    };
  body_s "body-max-tokens-deepseek"
    { (req ~provider:"deepseek" [ P.User "hi" ]) with max_tokens = Some 10 };
  body_s "body-parallel-no-tools"
    { (req [ P.User "hi" ]) with parallel_tool_calls = Some true };
  body_s "body-groq"
    {
      (req ~provider:"groq" ~model:"llama-3" [ P.User "hi" ]) with
      groq = true;
      tools = [ plain_tool ];
      user = Some "u1";
    };
  body_s "body-groq-oss"
    {
      (req ~provider:"groq" ~model:"openai/gpt-oss-120b" [ P.User "hi" ]) with
      groq = true;
    };
  body_s "body-groq-format"
    {
      (req ~provider:"groq" ~model:"llama-3" [ P.User "hi" ]) with
      groq = true;
      reasoning_format = Some "raw";
      include_reasoning = Some true;
    };
  body_s "body-groq-include"
    {
      (req ~provider:"groq" ~model:"llama-3" [ P.User "hi" ]) with
      groq = true;
      include_reasoning = Some false;
    };
  body_s "body-cache-ttl-24h"
    {
      (req [ P.User "hi" ]) with
      cache =
        Some
          (Ai_core.Cache_policy.Object
             {
               tools = None; system = None; messages = None;
               ttl = Some "24h";
             });
    };
  body_s "body-cache-ttl-other"
    {
      (req [ P.User "hi" ]) with
      cache =
        Some
          (Ai_core.Cache_policy.Object
             {
               tools = None; system = None; messages = None;
               ttl = Some "1h";
             });
    };
  body_s "body-cache-explicit"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool ];
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  body_s "body-update-merge"
    (req [ P.User "first"; P.System_update "note"; P.User "second" ]);
  body_s "body-update-standalone"
    (req [ P.System_update "note"; P.User "hi" ]);
  body_s "body-update-after-assistant"
    (req [ assistant ~text:"a" (); P.System_update "note" ]);
  body_s "body-update-merge-array"
    (req
       [
         P.User_content
           [
             text_part "look";
             media_part (url_asset "https://x/i.png" "image/png") None;
           ];
         P.System_update "note";
       ]);
  body_s "body-update-merge-marker"
    {
      (req [ P.User "first"; P.System_update "note" ]) with
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
      cache =
        Some
          (Ai_core.Cache_policy.Object
             {
               tools = Some false;
               system = Some false;
               messages = Some (Some (Ai_core.Cache_policy.Tail 2));
               ttl = None;
             });
    };
  body_s "body-tool-media-hoist"
    (req
       [
         P.Tool_result_content
           {
             id = "c1";
             content =
               [
                 text_part "see";
                 media_part (url_asset "https://x/i.png" "image/png") None;
               ];
           };
       ]);
  body_s "body-raised-media"
    (req
       [
         P.User_content
           [ media_part (ref_asset "p" "id" "image/png") None ];
       ]);
  body_s "body-raised-compaction"
    (req
       [
         P.Assistant_compaction
           { provider = "openai"; id = None; encrypted = None; text = Some "s" };
       ])
  ;
  out "== classify";
  let set_script problem code retry =
    Provider_error.script_problem := problem;
    Provider_error.script_reason :=
      {
        Provider_error.empty_reason with
        code;
        retry_after_ms = retry;
      }
  in
  set_script "rate-limit" (Some "rate_limit") (Some 1500);
  out ("classify-full "
       ^ err_s
           (P.classify ~message:"slow down" ~status:429 ~code:"fallback"
              ~raw_body:"{\"error\":{}}" ~url:"https://api.openai.com/v1"
              ~headers:[ ("X-Request-Id", "r1"); ("Retry-After", "2") ]
              ~retry_after_ms:2000 ~cause:"http" ()));
  out ("classify-call " ^ !Provider_error.last_call);
  set_script "unknown" None None;
  out ("classify-minimal "
       ^ err_s (P.classify ~message:"boom" ~code:"display" ()));
  out ("classify-call " ^ !Provider_error.last_call);
  out ("classify-status-no-headers "
       ^ err_s (P.classify ~message:"boom" ~status:500 ~url:"https://x" ()));
  out ("classify-call " ^ !Provider_error.last_call);
  out ("framing-error " ^ err_s (P.framing_error "SSE line exceeds 67108864 bytes"));
  out ("with-http "
       ^ err_s
           (P.with_http (P.framing_error "bad frame")
              ~url:"https://api.openai.com/v1" ~status:502
              ~headers:[ ("Content-Type", "text/event-stream") ]));
  out ("with-http-keeps-status "
       ^ err_s
           (P.with_http
              { (P.framing_error "bad") with status = Some 429 }
              ~url:"https://x" ~status:502 ~headers:[]));
  out "== map_finish_reason";
  List.iter
    (fun raw ->
      match P.map_finish_reason raw with
      | Ok reason ->
          out ("finish-reason " ^ raw ^ " ok " ^ Turn.finish_reason_to_string reason)
      | Error e -> out ("finish-reason " ^ raw ^ " " ^ err_s e))
    [
      "stop"; "end"; "length"; "model_context_window_exceeded";
      "content_filter"; "sensitive"; "function_call"; "tool_calls"; "error";
      "network_error"; "weird"; "";
    ];
  out "== map_usage";
  let usage_case label json =
    match P.map_usage json with
    | Some u -> out (label ^ " " ^ usage_s u)
    | None -> out (label ^ " none")
  in
  usage_case "usage-none" None;
  usage_case "usage-null" (Some M.Null);
  usage_case "usage-basic"
    (Some
       (obj
          [
            ("prompt_tokens", M.Int 100);
            ("completion_tokens", M.Int 20);
            ("total_tokens", M.Int 120);
          ]));
  usage_case "usage-details"
    (Some
       (obj
          [
            ("prompt_tokens", M.Int 100);
            ("completion_tokens", M.Int 20);
            ( "prompt_tokens_details",
              obj [ ("cached_tokens", M.Int 30); ("cache_write_tokens", M.Int 10) ] );
            ( "completion_tokens_details",
              obj [ ("reasoning_tokens", M.Int 5) ] );
          ]));
  usage_case "usage-reasoning-in-total"
    (Some
       (obj
          [
            ("prompt_tokens", M.Int 100);
            ("completion_tokens", M.Int 20);
            ("reasoning_tokens", M.Int 5);
            ("total_tokens", M.Int 125);
          ]));
  usage_case "usage-fallbacks"
    (Some
       (obj
          [
            ("prompt_tokens", M.Float 50.5);
            ("prompt_cache_hit_tokens", M.Int 10);
            ("cache_created_input_tokens", M.Int 4);
          ]));
  usage_case "usage-cached-top"
    (Some (obj [ ("prompt_tokens", M.Int 10); ("cached_tokens", M.Int 3) ]));
  usage_case "usage-cache-read"
    (Some
       (obj
          [ ("prompt_tokens", M.Int 10); ("cache_read_input_tokens", M.Int 3) ]));
  usage_case "usage-overcached"
    (Some
       (obj [ ("prompt_tokens", M.Int 10); ("cached_tokens", M.Int 30) ]));
  usage_case "usage-cost"
    (Some (obj [ ("prompt_tokens", M.Int 10); ("cost", M.Float 0.25) ]));
  usage_case "usage-cost-negative"
    (Some (obj [ ("cost", M.Float (-1.0)) ]));
  usage_case "usage-copilot"
    (Some
       (obj
          [
            ( "copilot_usage",
              obj [ ("total_nano_aiu", M.Float 25000000000.0) ] );
          ]));
  usage_case "usage-empty" (Some (obj []));
  out "== reasoning";
  let delta_s label delta =
    out
      (label ^ " scalar "
       ^ (match P.reasoning_delta delta with
          | Some (name, text) -> name ^ "=" ^ json_s (str text)
          | None -> "-"));
    out (label ^ " detail " ^ opt_s (P.reasoning_detail_text delta ~hide_summary:false));
    out (label ^ " detail-hidden " ^ opt_s (P.reasoning_detail_text delta ~hide_summary:true))
  in
  delta_s "reasoning-content" (obj [ ("reasoning_content", str "think") ]);
  delta_s "reasoning-plain" (obj [ ("reasoning", str "think2") ]);
  delta_s "reasoning-text" (obj [ ("reasoning_text", str "think3") ]);
  delta_s "reasoning-empty-first"
    (obj [ ("reasoning_content", str ""); ("reasoning", str "fallback") ]);
  delta_s "reasoning-none" (obj [ ("content", str "hi") ]);
  delta_s "reasoning-details"
    (obj
       [
         ("reasoning_content", str "scalar");
         ( "reasoning_details",
           M.Array
             [
               obj [ ("type", str "reasoning.text"); ("text", str "d1") ];
               obj [ ("type", str "reasoning.summary"); ("summary", str "d2") ];
               obj [ ("type", str "summary"); ("summary", str "d3") ];
               obj [ ("type", str "other"); ("text", str "dx") ];
               obj [ ("type", str "reasoning.text"); ("text", str "") ];
             ] );
       ]);
  delta_s "reasoning-details-empty"
    (obj [ ("reasoning_details", M.Array []) ]);
  delta_s "reasoning-details-nonarray"
    (obj [ ("reasoning_details", str "nope") ])
  ;
  out "== stream step";
  set_script "unknown" None None;
  let run_steps label ?metadata_key ?require_finish_reason ?include_raw
      ?custom_tools payloads =
    let parser =
      P.create_parser ?metadata_key ?require_finish_reason ?include_raw
        ?custom_tools ()
    in
    List.iteri
      (fun i payload ->
        events_result_s (label ^ "-" ^ string_of_int i) (P.step parser payload))
      payloads;
    out (label ^ " finished " ^ b01 parser.finished)
  in
  run_steps "stream-text"
    [
      "{\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}";
      "{\"choices\":[{\"delta\":{\"content\":\"lo\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "stream-reasoning"
    [
      "{\"choices\":[{\"delta\":{\"reasoning_content\":\"th\"}}]}";
      "{\"choices\":[{\"delta\":{\"reasoning\":\"ink\",\"content\":\"hi\"}}]}";
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "stream-refusal"
    [
      "{\"choices\":[{\"delta\":{\"refusal\":\"no\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "stream-tool"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{\\\"input\\\":\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\\\"q\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "stream-tool-bad-json"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{bad\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "stream-tool-noidx"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"function\":{\"arguments\":\"\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "stream-tool-two"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}},{\"id\":\"c2\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "stream-tool-missing"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "stream-length-tools"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"length\"}]}";
      "[DONE]";
    ];
  run_steps "stream-usage"
    [
      "{\"choices\":[],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":2,\"total_tokens\":12}}";
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "stream-usage-choice"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\",\"usage\":{\"prompt_tokens\":3}}]}";
      "[DONE]";
    ];
  run_steps "stream-error-frame"
    [ "{\"error\":{\"message\":\"bad key\",\"code\":\"invalid_api_key\"}}" ];
  run_steps "stream-error-int-code"
    [ "{\"error\":{\"message\":\"oops\",\"code\":500}}" ];
  run_steps "stream-error-float-code"
    [ "{\"error\":{\"message\":\"oops\",\"code\":429.9}}" ];
  run_steps "stream-error-null"
    [
      "{\"error\":null,\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "stream-error-nonobject" [ "{\"error\":\"nope\"}" ];
  run_steps "stream-invalid" [ "not json" ];
  run_steps "stream-empty-object" [ "{}"; "[DONE]" ];
  run_steps "stream-no-finish" [ "{\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}"; "[DONE]" ];
  run_steps "stream-no-finish-allowed" ~require_finish_reason:false
    [ "{\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}"; "[DONE]" ];
  run_steps "stream-finish-error"
    [ "{\"choices\":[{\"delta\":{},\"finish_reason\":\"error\"}]}" ];
  run_steps "stream-finish-network"
    [ "{\"choices\":[{\"delta\":{},\"finish_reason\":\"network_error\"}]}" ];
  run_steps "stream-finish-native"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\",\"native_finish_reason\":\"eos\"}]}";
      "[DONE]";
    ];
  run_steps "stream-after-finish"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"c1\"}]}}]}";
    ];
  run_steps "stream-after-finish-empty"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0}]}}]}";
      "[DONE]";
    ];
  run_steps "stream-include-raw" ~include_raw:true
    [
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "stream-custom"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"patch\",\"input\":\"raw \"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"custom\":{\"input\":\"text\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "stream-custom-options"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"patch\",\"input\":\"// @options: {\\\"timeout\\\":5}\\nraw\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ]
  ;
  out "== parse_sse";
  set_script "unknown" None None;
  let sse_s label ?metadata_key ?require_finish_reason ?include_raw
      ?custom_tools body =
    events_result_s label
      (P.parse_sse ?metadata_key ?require_finish_reason ?include_raw
         ?custom_tools body)
  in
  sse_s "sse-basic"
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "sse-no-done"
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\n";
  sse_s "sse-crlf"
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\r\n\r\ndata: [DONE]\r\n\r\n";
  sse_s "sse-cr"
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\r\rdata: [DONE]\r\r";
  sse_s "sse-comments"
    ": keepalive\n\ndata: null\n\ndata:\n\ndata: : keepalive\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "sse-multiline"
    "data: {\"choices\":[{\"delta\":\ndata: {\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "sse-event-field"
    "event: message\ndata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\nid: 1\nretry: 100\ndata: [DONE]\n\n";
  sse_s "sse-bom"
    "\xef\xbb\xbfdata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "sse-incomplete-tail"
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]";
  sse_s "sse-after-done"
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"late\"}}]}\n\n";
  sse_s "sse-terminal-error"
    "data: {\"error\":{\"message\":\"boom\"}}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"late\"}}]}\n\n";
  sse_s "sse-empty" "";
  sse_s "sse-only-done" "data: [DONE]\n\n";
  sse_s "sse-include-raw" ~include_raw:true
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "sse-no-space"
    "data:{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata:[DONE]\n\n";
  sse_s "sse-field-only"
    "data\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"

(* AD12 coverage expansion A: json/media/lower/detect/cache/body edges. *)
let () =
  out "== x json floats";
  List.iter
    (fun (label, j) -> out (label ^ " " ^ json_s j))
    [
      ("xf-inf", M.Float infinity);
      ("xf-neg-inf", M.Float neg_infinity);
      ("xf-nan", M.Float nan);
      ("xf-int-big", M.Float 1234567.0);
      ("xf-int-1e15", M.Float 1e15);
      ("xf-neg-half", M.Float (-0.5));
      ("xf-small-g", M.Float 1e-5);
      ("xf-g-boundary", M.Float 999999.5);
      ("xf-g-exp", M.Float 1.23456789e20);
      ("xf-third", M.Float (1.0 /. 3.0));
      ("xf-int-max", M.Int 4611686018427387903);
      ("xf-int-min", M.Int (-4611686018427387904));
      ("xf-str-del", str "a\127b/c");
      ("xf-str-utf8", str "caf\xc3\xa9 \xe4\xb8\xad");
      ("xf-empty-obj", obj []);
      ("xf-empty-arr", M.Array []);
      ("xf-deep", M.Array [ M.Array [ M.Array [ obj [ ("k", M.Bool false) ] ] ] ]);
    ];
  out "== x fields edge";
  let weird =
    obj
      [
        ("b", M.Bool true);
        ("a", M.Array [ M.Int 1 ]);
        ("o", obj [ ("x", M.Int 2) ]);
        ("inf", M.Float infinity);
        ("nan", M.Float nan);
        ("huge", M.Float 1e30);
        ("neghuge", M.Float (-1e30));
      ]
  in
  out ("xf-field-bool " ^ opt_json (P.field "b" weird));
  out ("xf-field-null-json " ^ opt_json (P.field "b" M.Null));
  out ("xf-field-string-json " ^ opt_json (P.field "b" (str "s")));
  out ("xf-string-missing " ^ opt_s (P.string_field "zz" weird));
  out ("xf-float-bool " ^ opt_f (P.float_field "b" weird));
  out ("xf-float-missing " ^ opt_f (P.float_field "zz" weird));
  out ("xf-int-bool " ^ opt_i (P.int_field "b" weird));
  out ("xf-int-inf " ^ opt_i (P.int_field "inf" weird));
  out ("xf-int-nan " ^ opt_i (P.int_field "nan" weird));
  out ("xf-int-huge " ^ opt_i (P.int_field "huge" weird));
  out ("xf-int-neghuge " ^ opt_i (P.int_field "neghuge" weird));
  out "== x message_of_json numbers";
  List.iter
    (fun (label, n) ->
      out (label ^ " " ^ json_s (P.message_of_json (Json.Number n))))
    [
      ("xn-underscore", "1_000");
      ("xn-plus", "+5");
      ("xn-space", " 5");
      ("xn-trail-space", "5 ");
      ("xn-hex", "0x10");
      ("xn-big-int", "4611686018427387903");
      ("xn-over-int", "4611686018427387904");
      ("xn-neg-over", "-4611686018427387905");
      ("xn-exp-big", "1e999");
      ("xn-exp-small", "1e-999");
      ("xn-negzero", "-0");
      ("xn-negzero-float", "-0.0");
      ("xn-alpha", "abc");
      ("xn-empty", "");
      ("xn-dot", ".5");
      ("xn-trail-dot", "5.");
      ("xn-inf", "inf");
      ("xn-nan", "nan");
      ("xn-oct", "0o17");
      ("xn-bin", "0b101");
      ("xn-neg-hex", "-0x10");
      ("xn-plus-hex", "+0x10");
      ("xn-hex-underscore", "0x_10");
      ("xn-double-underscore", "1__000");
      ("xn-lead-underscore", "_1000");
      ("xn-trail-underscore", "1000_");
      ("xn-hex-float", "0x1p4");
      ("xn-float-underscore", "1_0.5");
      ("xn-upper-hex", "0X1F");
    ];
  List.iter
    (fun (label, j) ->
      out (label ^ " of-message " ^ Json.to_string (P.json_of_message j)))
    [
      ("xj-inf", M.Float infinity);
      ("xj-nan", M.Float nan);
      ("xj-int-float", M.Float 100.0);
      ("xj-negzero", M.Float (-0.0));
    ];
  out "== x native_header edge";
  let nh label entries =
    out
      (label ^ " "
       ^ (match P.native_header entries with
          | Some j -> Json.to_string j
          | None -> "-"))
  in
  nh "xnh-second"
    (Some [ ("a", str "x"); ("b", obj [ ("header", str "h2") ]) ]);
  nh "xnh-empty-header" (Some [ ("a", obj [ ("header", str "") ]) ]);
  nh "xnh-first-wins"
    (Some
       [
         ("a", obj [ ("header", str "first") ]);
         ("b", obj [ ("header", str "second") ]);
       ]);
  nh "xnh-nested" (Some [ ("a", obj [ ("header", obj [ ("header", str "in") ]) ]) ]);
  out "== x custom_tools edge";
  let customs_s label tools formats =
    let customs = P.custom_tools tools formats in
    out (label ^ " count " ^ string_of_int (List.length customs));
    List.iter
      (fun (name, (c : Ai_freeform.custom)) ->
        out (label ^ " custom " ^ name ^ " field=" ^ c.field))
      customs
  in
  let native_tool =
    P.make_tool ~name:"hosted" ~description:"Hosted" ~input_schema:schema
      ~native:(obj [ ("openai", obj [ ("type", str "web_search") ]) ])
      ~freeform:(Ai_freeform.Text None) ()
  in
  let async_tool =
    P.make_tool ~name:"slow" ~description:"Slow" ~input_schema:schema
      ~async_:true ~freeform:(Ai_freeform.Text (Some "payload")) ()
  in
  let lark_field_tool =
    P.make_tool ~name:"gram2" ~description:"G2" ~input_schema:schema
      ~freeform:(Ai_freeform.Lark { grammar = "start: /.+/"; field = Some "code" })
      ()
  in
  customs_s "xct-native" [ native_tool ] [ "text" ];
  customs_s "xct-async-field" [ async_tool ] [ "text" ];
  customs_s "xct-lark-field" [ lark_field_tool ] [ "lark" ];
  customs_s "xct-unknown-format" [ freeform_tool ] [ "regex" ];
  customs_s "xct-dup-names" [ freeform_tool; freeform_tool ] [ "text" ];
  customs_s "xct-empty" [] [ "text" ];
  out "== x audio_format edge";
  List.iter
    (fun mt -> out ("audio [" ^ mt ^ "] -> " ^ P.audio_format mt))
    [ "audio/"; "/mpeg"; "audio/x-"; "x-mpeg"; "audio/MPEG"; ""; "audio/x-wave" ];
  out "== x lower_media edge";
  raised_s "xm-audio-ref" (fun () ->
      P.lower_media_part (ref_asset "p" "id" "audio/mpeg") None);
  raised_s "xm-pdf-url" (fun () ->
      P.lower_media_part (url_asset "https://x/d.pdf" "application/pdf") None);
  raised_s "xm-image-bytes" (fun () ->
      P.lower_media_part (bytes_asset "img" "image/png") None);
  raised_s "xm-video-b64" (fun () ->
      P.lower_media_part (b64_asset "dmlk" "video/mp4") None);
  raised_s "xm-image-params" (fun () ->
      P.lower_media_part (url_asset "https://x/i.png" "image/png; charset=binary") None);
  raised_s "xm-pdf-case" (fun () ->
      P.lower_media_part (bytes_asset "%PDF" "Application/PDF") None);
  raised_s "xm-audio-filename" (fun () ->
      P.lower_media_part (bytes_asset "hello" "audio/ogg") (Some "a.ogg"));
  raised_s "xm-bytes-1" (fun () ->
      P.lower_media_part (bytes_asset "a" "image/png") None);
  raised_s "xm-bytes-2" (fun () ->
      P.lower_media_part (bytes_asset "ab" "image/png") None);
  raised_s "xm-bytes-empty" (fun () ->
      P.lower_media_part (bytes_asset "" "image/png") None);
  raised_s "xm-unsupported-case" (fun () ->
      P.lower_media_part (bytes_asset "x" "Text/Plain; charset=utf-8") None);
  out "== x lower_user_content edge";
  let marker = Some (obj [ ("type", str "ephemeral") ]) in
  raised_s "xu-marker-media-first" (fun () ->
      P.lower_user_content marker
        [
          media_part (url_asset "https://x/i.png" "image/png") None;
          text_part "t1";
          text_part "t2";
        ]);
  raised_s "xu-marker-media-only" (fun () ->
      P.lower_user_content marker
        [ media_part (url_asset "https://x/i.png" "image/png") None ]);
  raised_s "xu-marker-empty" (fun () -> P.lower_user_content marker []);
  raised_s "xu-empty-texts" (fun () ->
      P.lower_user_content None [ text_part ""; text_part "" ]);
  raised_s "xu-raised-media" (fun () ->
      P.lower_user_content None
        [ text_part "a"; media_part (ref_asset "p" "id" "image/png") None ]);
  out "== x wrap edge";
  out ("xwrap-escaped " ^ json_s (str (P.wrap_system_update "&amp; &lt;x&gt;")));
  out ("xwrap-utf8 " ^ json_s (str (P.wrap_system_update "a\xe4\xb8\xadb")));
  out "== x lower_message edge";
  let lower_s label ?custom ?groq message =
    raised_s label (fun () -> P.lower_message ?custom ?groq message)
  in
  lower_s "xlm-reasoning-empty" (assistant ~text:"a" ~reasoning:"" ());
  lower_s "xlm-reasoning-parts"
    (assistant ~text:"a"
       ~reasoning_parts:[ ("part1", None); ("part2", Some [ ("openai", obj []) ]) ]
       ());
  lower_s "xlm-call-string-input"
    (assistant ~tool_calls:[ call "c1" "search" (str "raw") ] ());
  lower_s "xlm-call-null-input"
    (assistant ~tool_calls:[ call "c1" "search" M.Null ] ());
  lower_s "xlm-call-array-input"
    (assistant ~tool_calls:[ call "c1" "search" (M.Array [ M.Int 1 ]) ] ());
  let customs = P.custom_tools [ freeform_tool ] [ "text" ] in
  lower_s "xlm-custom-missing-field" ~custom:customs
    (assistant ~tool_calls:[ call "c1" "patch" (obj [ ("timeout", M.Int 1) ]) ] ());
  lower_s "xlm-custom-nonstring-field" ~custom:customs
    (assistant ~tool_calls:[ call "c1" "patch" (obj [ ("input", M.Int 3) ]) ] ());
  let lark_customs = P.custom_tools [ lark_tool ] [ "lark" ] in
  lower_s "xlm-custom-lark" ~custom:lark_customs
    (assistant ~tool_calls:[ call "c1" "grammar" (obj [ ("input", str "code") ]) ] ());
  lower_s "xlm-user-content-empty" (P.User_content []);
  lower_s "xlm-assistant-content-empty" (P.Assistant_content []);
  lower_s "xlm-tool-content-empty"
    (P.Tool_result_content { id = "c1"; content = [] });
  lower_s "xlm-tool-content-media-only"
    (P.Tool_result_content
       {
         id = "c1";
         content = [ media_part (url_asset "https://x/i.png" "image/png") None ];
       });
  lower_s "xlm-effort-none" (P.Effort_update None);
  lower_s "xlm-assistant-empty" (assistant ());
  lower_s "xlm-groq-no-reasoning" ~groq:true (assistant ~text:"a" ());
  out "== x lower_cached edge";
  let cached_s label ?custom ?groq marker message =
    raised_s label (fun () ->
        P.lower_message_cached ?custom ?groq marker message)
  in
  cached_s "xlc-assistant-reasoning-tools" marker
    (assistant ~reasoning:"r"
       ~tool_calls:[ call "c1" "search" (obj []) ] ());
  cached_s "xlc-groq-reasoning" ~groq:true marker
    (assistant ~text:"a" ~reasoning:"r" ());
  cached_s "xlc-user-media-first" marker
    (P.User_content
       [
         media_part (url_asset "https://x/i.png" "image/png") None;
         text_part "after";
       ]);
  cached_s "xlc-assistant-content-media" marker
    (P.Assistant_content
       [ media_part (url_asset "https://x/i.png" "image/png") None ]);
  cached_s "xlc-effort" marker (P.Effort_update (Some "low"));
  cached_s "xlc-compaction" marker
    (P.Assistant_compaction
       { provider = "openai"; id = None; encrypted = None; text = Some "s" });
  cached_s "xlc-tool-content-media" marker
    (P.Tool_result_content
       {
         id = "c1";
         content =
           [
             text_part "see";
             media_part (url_asset "https://x/i.png" "image/png") None;
           ];
       });
  out "== x lower_messages edge";
  let messages_s label ?custom ?groq marker message =
    match
      (try Ok (P.lower_messages_cached ?custom ?groq marker message)
       with Failure msg -> Error msg)
    with
    | Ok items ->
        out (label ^ " ok " ^ string_of_int (List.length items));
        List.iter (fun j -> out (label ^ " item " ^ json_s j)) items
    | Error msg -> out (label ^ " raised " ^ json_s (str msg))
  in
  messages_s "xlms-tool-two-media" marker
    (P.Tool_result_content
       {
         id = "c1";
         content =
           [
             media_part (url_asset "https://x/a.png" "image/png") None;
             text_part "mid";
             media_part (url_asset "https://x/b.png" "image/png") None;
           ];
       });
  messages_s "xlms-tool-raised-media" None
    (P.Tool_result_content
       {
         id = "c1";
         content = [ media_part (ref_asset "p" "id" "image/png") None ];
       });
  messages_s "xlms-tool-empty" marker
    (P.Tool_result_content { id = "c1"; content = [] });
  messages_s "xlms-assistant-marker" marker (assistant ~text:"a" ());
  out "== x has_tool_history edge";
  out ("xhist-empty " ^ b01 (P.has_tool_history []));
  out
    ("xhist-content "
     ^ b01
         (P.has_tool_history
            [ P.Tool_result_content { id = "c"; content = [] } ]));
  out
    ("xhist-effort "
     ^ b01 (P.has_tool_history [ P.Effort_update None; P.User "hi" ]))

let () =
  out "== x detect edge";
  List.iter
    (fun (provider, base_url) ->
      let r = req ~provider ~base_url [ P.User "hi" ] in
      out
        (Printf.sprintf "xdetect %s|%s max=%s store=%s strict=%s" provider
           base_url (P.max_tokens_field r) (b01 (P.supports_store r))
           (b01 (P.supports_strict_mode r))))
    [
      ("zai-coding-plan", "");
      ("zhipuai", "");
      ("custom", "https://api.moonshot.ai/v1");
      ("custom", "https://api.cerebras.ai/v1");
      ("custom", "https://llm.chutes.ai/v1");
      ("custom", "https://x.services.ai.azure.com/v1");
      ("OpenAI", "");
      ("custom", "https://example.com/deepseek.com/v1");
      ("custom", "https://api.moonshot.cn.evil.com/v1");
      ("groq", "");
    ];
  out "== x explicit edge";
  let explicit_s = function
    | Ai_core.Cache_policy.No_explicit -> "none"
    | Ai_core.Cache_policy.Explicit_all -> "all"
    | Ai_core.Cache_policy.Explicit_targets { targets; max_breakpoints } ->
        "targets:" ^ String.concat "," targets ^ ":" ^ opt_i max_breakpoints
  in
  List.iter
    (fun (label, r) -> out (label ^ " " ^ explicit_s (P.explicit_of_request r)))
    [
      ("xexp-do-case", req ~provider:"DigitalOcean" [ P.User "hi" ]);
      ( "xexp-openrouter-tilde-qwen",
        req ~provider:"openrouter" ~model:"~qwen/qwen3" [ P.User "hi" ] );
      ( "xexp-openrouter-alibaba",
        req ~provider:"openrouter" ~model:"alibaba/qwen3" [ P.User "hi" ] );
      ("xexp-alibaba-short", req ~provider:"alibaba" ~model:"qwe" [ P.User "hi" ]);
      ("xexp-alibaba-exact", req ~provider:"alibaba" ~model:"qwen" [ P.User "hi" ]);
      ( "xexp-override-none",
        {
          (req ~provider:"digitalocean" [ P.User "hi" ]) with
          cache_explicit = Some Ai_core.Cache_policy.No_explicit;
        } );
      ( "xexp-override-targets",
        {
          (req [ P.User "hi" ]) with
          cache_explicit =
            Some
              (Ai_core.Cache_policy.Explicit_targets
                 { targets = [ "tools" ]; max_breakpoints = Some 1 });
        } );
    ];
  out "== x cache edge";
  let hint ttl : Ai_core.Cache_policy.hint = { ttl } in
  let manual_s (m : Ai_core.Cache_policy.manual) =
    let ih hints =
      String.concat ","
        (List.map
           (fun (i, (h : Ai_core.Cache_policy.hint)) ->
             string_of_int i ^ ":" ^ opt_s h.ttl)
           hints)
    in
    Printf.sprintf "manual tools=[%s] system=[%s] messages=[%s]" (ih m.tool_hints)
      (ih m.system_hints)
      (String.concat ","
         (List.map
            (fun ((i, p), (h : Ai_core.Cache_policy.hint)) ->
              Printf.sprintf "%d.%d:%s" i p (opt_s h.ttl))
            m.message_hints))
  in
  let markers_s label r =
    let message_markers, tool_markers = P.cache_markers r in
    out (label ^ " placement " ^ manual_s (P.cache_placement r));
    out
      (label ^ " message-markers "
       ^ String.concat ","
           (List.map
              (fun (i, m) -> string_of_int i ^ "=" ^ opt_json m)
              message_markers));
    out
      (label ^ " tool-markers "
       ^ String.concat "," (List.map opt_json tool_markers))
  in
  let obj_policy tools system messages ttl =
    Some
      (Ai_core.Cache_policy.Object { tools; system; messages; ttl })
  in
  markers_s "xcache-auto-policy"
    {
      (req [ P.System "sys"; P.User "hi"; assistant ~text:"a" () ]) with
      tools = [ plain_tool ];
      cache = Some Ai_core.Cache_policy.Auto;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-messages-none"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool ];
      cache = obj_policy None None (Some None) None;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-latest-assistant"
    {
      (req [ P.User "u1"; assistant ~text:"a1" (); P.User "u2" ])
      with
      cache =
        obj_policy (Some false) (Some false)
          (Some (Some Ai_core.Cache_policy.Latest_assistant)) None;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-latest-user-none"
    {
      (req [ assistant ~text:"a1" () ]) with
      cache =
        obj_policy (Some false) (Some false)
          (Some (Some Ai_core.Cache_policy.Latest_user_message)) None;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-tail0"
    {
      (req [ P.User "u1"; P.User "u2" ]) with
      cache =
        obj_policy (Some false) (Some false)
          (Some (Some (Ai_core.Cache_policy.Tail 0))) None;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-tail-big"
    {
      (req [ P.User "u1"; assistant ~text:"a1" () ]) with
      cache =
        obj_policy (Some false) (Some false)
          (Some (Some (Ai_core.Cache_policy.Tail 99))) None;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-tail-negative"
    {
      (req [ P.User "u1" ]) with
      cache =
        obj_policy (Some false) (Some false)
          (Some (Some (Ai_core.Cache_policy.Tail (-1)))) None;
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-system-three"
    {
      (req [ P.System "s1"; P.System "s2"; P.System "s3" ]) with
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-manual-out-of-range"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool ];
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
      cache_manual =
        {
          tool_hints = [ (5, hint (Some "1h")) ];
          system_hints = [ (3, hint None) ];
          message_hints = [ ((9, 0), hint None); ((1, 7), hint None) ];
        };
    };
  markers_s "xcache-manual-duplicate"
    {
      (req [ P.User "hi" ]) with
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
      cache_manual =
        {
          tool_hints = [];
          system_hints = [];
          message_hints = [ ((0, 0), hint (Some "first")); ((0, 0), hint (Some "second")) ];
        };
    };
  markers_s "xcache-manual-reasoning-part"
    {
      (req [ assistant ~text:"a" ~reasoning:"r" () ]) with
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
      cache_manual =
        {
          tool_hints = [];
          system_hints = [];
          message_hints = [ ((0, 0), hint (Some "reason")); ((0, 1), hint (Some "text")) ];
        };
    };
  markers_s "xcache-media-only-user"
    {
      (req
         [
           P.User_content
             [ media_part (url_asset "https://x/i.png" "image/png") None ];
         ])
      with
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  markers_s "xcache-targets-tools-only"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool; freeform_tool ];
      cache_explicit =
        Some
          (Ai_core.Cache_policy.Explicit_targets
             { targets = [ "tools" ]; max_breakpoints = None });
    };
  markers_s "xcache-targets-cap1"
    {
      (req [ P.System "sys"; P.User "u1"; P.User "u2" ]) with
      tools = [ plain_tool ];
      cache_explicit =
        Some
          (Ai_core.Cache_policy.Explicit_targets
             {
               targets = [ "system"; "messages"; "tools" ];
               max_breakpoints = Some 1;
             });
    };
  markers_s "xcache-targets-cap0"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool ];
      cache_explicit =
        Some
          (Ai_core.Cache_policy.Explicit_targets
             {
               targets = [ "system"; "messages"; "tools" ];
               max_breakpoints = Some 0;
             });
    };
  markers_s "xcache-empty"
    { (req []) with cache_explicit = Some Ai_core.Cache_policy.Explicit_all };
  out "== x body edge";
  body_s "xbody-empty" (req []);
  body_s "xbody-only-system" (req [ P.System "sys" ]);
  let native_tool =
    P.make_tool ~name:"hosted" ~description:"Hosted" ~input_schema:schema
      ~native:(obj [ ("openai", obj [ ("type", str "web_search") ]) ]) ()
  in
  body_s "xbody-native-tool"
    { (req [ P.User "hi" ]) with tools = [ native_tool ] };
  let async_tool =
    P.make_tool ~name:"slow" ~description:"Slow" ~input_schema:schema
      ~async_:true ()
  in
  body_s "xbody-async-tool" { (req [ P.User "hi" ]) with tools = [ async_tool ] };
  body_s "xbody-stop-empty" { (req [ P.User "hi" ]) with stop = Some [] };
  body_s "xbody-metadata-empty"
    { (req [ P.User "hi" ]) with metadata = Some [] };
  body_s "xbody-max-tokens-zero"
    { (req [ P.User "hi" ]) with max_tokens = Some 0 };
  body_s "xbody-seed-negative" { (req [ P.User "hi" ]) with seed = Some (-1) };
  body_s "xbody-store-false" { (req [ P.User "hi" ]) with store = Some false };
  body_s "xbody-store-false-unsupported"
    {
      (req ~provider:"custom" ~base_url:"https://example.com" [ P.User "hi" ])
      with
      store = Some false;
    };
  body_s "xbody-cache-key-empty"
    { (req [ P.User "hi" ]) with prompt_cache_key = Some "" };
  body_s "xbody-groq-user-only"
    {
      (req ~provider:"groq" ~model:"llama-3" [ P.User "hi" ]) with
      groq = true;
      user = Some "u9";
    };
  body_s "xbody-groq-oss-upper"
    {
      (req ~provider:"groq" ~model:"OpenAI/GPT-OSS-20b" [ P.User "hi" ]) with
      groq = true;
    };
  body_s "xbody-groq-reasoning-replay"
    {
      (req ~provider:"groq" ~model:"llama-3"
         [ assistant ~text:"a" ~reasoning:"r" (); P.User "hi" ])
      with
      groq = true;
      tools = [ plain_tool ];
    };
  body_s "xbody-ttl-with-markers"
    {
      (req [ P.System "sys"; P.User "hi" ]) with
      tools = [ plain_tool ];
      cache = obj_policy None None None (Some "24h");
      cache_explicit = Some Ai_core.Cache_policy.Explicit_all;
    };
  body_s "xbody-update-consecutive"
    (req [ P.User "first"; P.System_update "n1"; P.System_update "n2" ]);
  body_s "xbody-update-after-tool"
    (req
       [
         P.Tool_result { id = "c1"; content = "done" };
         P.System_update "note";
       ]);
  body_s "xbody-update-after-user-content"
    (req
       [
         P.User_content [ text_part "a"; text_part "b" ];
         P.System_update "note";
       ]);
  body_s "xbody-system-after-user"
    (req [ P.User "hi"; P.System "late"; P.User "again" ]);
  body_s "xbody-effort" (req [ P.User "hi"; P.Effort_update (Some "high") ]);
  body_s "xbody-reasoning-parts"
    (req
       [
         assistant ~text:"a"
           ~reasoning_parts:[ ("p1", None) ]
           ();
       ]);
  body_s "xbody-choice-dup-tools"
    {
      (req [ P.User "hi" ]) with
      tools = [ plain_tool; plain_tool ];
      tool_choice = Some (P.Function "search");
    };
  body_s "xbody-temperature-nan"
    { (req [ P.User "hi" ]) with temperature = Some nan };
  body_s "xbody-temperature-inf"
    { (req [ P.User "hi" ]) with temperature = Some infinity }

(* AD12 coverage expansion B: classify/usage/reasoning/stream/sse. *)
let () =
  out "== x classify edge";
  let set_script problem code retry =
    Provider_error.script_problem := problem;
    Provider_error.script_reason :=
      { Provider_error.empty_reason with code; retry_after_ms = retry }
  in
  set_script "server" None (Some 250);
  out
    ("xclassify-headers-no-status "
     ^ err_s
         (P.classify ~message:"m" ~headers:[ ("X-A", "1") ] ~url:"https://x"
            ~cause:"c1" ()));
  out ("classify-call " ^ !Provider_error.last_call);
  out
    ("xclassify-status-empty-headers "
     ^ err_s (P.classify ~message:"m" ~status:503 ~headers:[] ()));
  out ("classify-call " ^ !Provider_error.last_call);
  set_script "quota" (Some "quota_exceeded") None;
  out
    ("xclassify-script-code "
     ^ err_s
         (P.classify ~message:"m" ~status:429 ~headers:[ ("Retry-After", "9") ]
            ~retry_after_ms:9000 ()));
  out ("classify-call " ^ !Provider_error.last_call);
  out
    ("xwith-http-preserves "
     ^ err_s
         (P.with_http
            {
              (P.framing_error "bad") with
              code = Some "c9";
              retry_after_ms = Some 7;
              body = Some "rawbody";
              cause = Some "decode";
            }
            ~url:"https://x" ~status:502 ~headers:[ ("X-B", "2") ]));
  out "== x finish reason edge";
  List.iter
    (fun raw ->
      match P.map_finish_reason raw with
      | Ok reason ->
          out
            ("xfinish-reason [" ^ raw ^ "] ok "
             ^ Turn.finish_reason_to_string reason)
      | Error e -> out ("xfinish-reason [" ^ raw ^ "] " ^ err_s e))
    [ "STOP"; " stop"; "stop "; "tool-calls"; "content-filter" ];
  out "== x usage edge";
  let usage_case label json =
    match P.map_usage json with
    | Some u -> out (label ^ " " ^ usage_s u)
    | None -> out (label ^ " none")
  in
  usage_case "xusage-string" (Some (str "nope"));
  usage_case "xusage-array" (Some (M.Array []));
  usage_case "xusage-bool" (Some (M.Bool true));
  usage_case "xusage-details-nonobj"
    (Some
       (obj
          [
            ("prompt_tokens", M.Int 100);
            ("prompt_tokens_details", str "x");
            ("prompt_cache_hit_tokens", M.Int 10);
            ("cache_created_input_tokens", M.Int 4);
            ("completion_tokens_details", M.Int 3);
            ("reasoning_tokens", M.Int 6);
          ]));
  usage_case "xusage-details-fallback"
    (Some
       (obj
          [
            ("prompt_tokens", M.Int 100);
            ("prompt_tokens_details", obj [ ("other", M.Int 1) ]);
            ("prompt_cache_hit_tokens", M.Int 10);
            ("completion_tokens_details", obj []);
            ("reasoning_tokens", M.Int 6);
          ]));
  usage_case "xusage-total-mismatch"
    (Some
       (obj
          [
            ("prompt_tokens", M.Int 100);
            ("completion_tokens", M.Int 20);
            ("reasoning_tokens", M.Int 5);
            ("total_tokens", M.Int 120);
          ]));
  usage_case "xusage-input-only" (Some (obj [ ("prompt_tokens", M.Int 10) ]));
  usage_case "xusage-completion-reasoning"
    (Some
       (obj [ ("completion_tokens", M.Int 20); ("reasoning_tokens", M.Int 5) ]));
  usage_case "xusage-negative"
    (Some
       (obj
          [
            ("prompt_tokens", M.Int (-10));
            ("completion_tokens", M.Int (-2));
            ("cached_tokens", M.Int 3);
          ]));
  usage_case "xusage-cost-zero" (Some (obj [ ("cost", M.Float 0.0) ]));
  usage_case "xusage-cost-nan"
    (Some
       (obj
          [
            ("cost", M.Float nan);
            ("copilot_usage", obj [ ("total_nano_aiu", M.Float 1e11) ]);
          ]));
  usage_case "xusage-cost-inf" (Some (obj [ ("cost", M.Float infinity) ]));
  usage_case "xusage-copilot-negative"
    (Some
       (obj
          [
            ( "copilot_usage",
              obj [ ("total_nano_aiu", M.Float (-5.0)) ] );
          ]));
  usage_case "xusage-copilot-nonobj"
    (Some (obj [ ("copilot_usage", str "x") ]));
  usage_case "xusage-cost-precedence"
    (Some
       (obj
          [
            ("cost", M.Float 0.5);
            ("copilot_usage", obj [ ("total_nano_aiu", M.Float 1e11) ]);
          ]));
  out "== x reasoning edge";
  let delta_s label delta =
    out
      (label ^ " scalar "
       ^ (match P.reasoning_delta delta with
          | Some (name, text) -> name ^ "=" ^ json_s (str text)
          | None -> "-"));
    out
      (label ^ " detail "
       ^ opt_s (P.reasoning_detail_text delta ~hide_summary:false));
    out
      (label ^ " detail-hidden "
       ^ opt_s (P.reasoning_detail_text delta ~hide_summary:true))
  in
  delta_s "xreasoning-nonobj" (str "x");
  delta_s "xreasoning-details-items"
    (obj
       [
         ( "reasoning_details",
           M.Array
             [
               str "junk";
               obj [ ("text", str "notype") ];
               obj [ ("type", str "reasoning.text"); ("text", M.Int 3) ];
               obj [ ("type", str "reasoning.summary"); ("summary", str "") ];
               obj [ ("type", str "summary"); ("summary", str "bare") ];
             ] );
       ]);
  delta_s "xreasoning-all-empty"
    (obj
       [
         ("reasoning_content", str "");
         ("reasoning", str "");
         ("reasoning_text", str "");
       ]);
  delta_s "xreasoning-nonstring"
    (obj [ ("reasoning_content", M.Int 3); ("reasoning", str "yes") ])

let () =
  out "== x stream step";
  Provider_error.script_problem := "unknown";
  Provider_error.script_reason := Provider_error.empty_reason;
  let run_steps label ?metadata_key ?require_finish_reason ?include_raw
      ?custom_tools payloads =
    let parser =
      P.create_parser ?metadata_key ?require_finish_reason ?include_raw
        ?custom_tools ()
    in
    List.iteri
      (fun i payload ->
        events_result_s (label ^ "-" ^ string_of_int i) (P.step parser payload))
      payloads;
    out (label ^ " finished " ^ b01 parser.finished)
  in
  run_steps "xs-nonobject" [ "[]"; "\"x\""; "42"; "null"; "true" ];
  run_steps "xs-choices-shapes"
    [
      "{\"choices\":{}}";
      "{\"choices\":[42]}";
      "{\"choices\":[{\"delta\":\"x\",\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-content-shapes"
    [
      "{\"choices\":[{\"delta\":{\"content\":42}}]}";
      "{\"choices\":[{\"delta\":{\"content\":\"\"}}]}";
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-refusal-empty"
    [
      "{\"choices\":[{\"delta\":{\"refusal\":\"\"}}]}";
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-refusal-content"
    [
      "{\"choices\":[{\"delta\":{\"content\":\"pre\",\"refusal\":\"no\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-refusal-tools"
    [
      "{\"choices\":[{\"delta\":{\"refusal\":\"no\",\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xs-reasoning-details-stream"
    [
      "{\"choices\":[{\"delta\":{\"reasoning_content\":\"scalar\",\"reasoning_details\":[{\"type\":\"reasoning.text\",\"text\":\"detail\"},{\"type\":\"summary\",\"summary\":\"bare\"}]}}]}";
      "{\"choices\":[{\"delta\":{\"reasoning_details\":[{\"type\":\"summary\",\"summary\":\"bare2\"}]},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-reasoning-after-text"
    [
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}";
      "{\"choices\":[{\"delta\":{\"reasoning\":\"late\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-finish-shapes"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":42}]}";
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"length\"}]}";
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-finish-then-content"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[{\"delta\":{\"content\":\"late\"}}]}";
      "[DONE]";
    ];
  run_steps "xs-usage-after-finish"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[],\"usage\":{\"prompt_tokens\":7}}";
      "[DONE]";
    ];
  run_steps "xs-two-choices"
    [
      "{\"choices\":[{\"delta\":{\"content\":\"first\"}},{\"delta\":{\"content\":\"second\"},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-native-finish-shapes"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\",\"native_finish_reason\":42}]}";
      "[DONE]";
    ];
  run_steps "xs-content-filter-tools"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{}\"}}]},\"finish_reason\":\"content_filter\"}]}";
      "[DONE]";
    ];
  run_steps "xs-unknown-finish-tools"
    [
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"weird\"}]}";
      "[DONE]";
    ];
  run_steps "xs-stop-with-tools"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ]

let () =
  out "== x stream tools";
  Provider_error.script_problem := "unknown";
  Provider_error.script_reason := Provider_error.empty_reason;
  let run_steps label ?metadata_key ?require_finish_reason ?include_raw
      ?custom_tools payloads =
    let parser =
      P.create_parser ?metadata_key ?require_finish_reason ?include_raw
        ?custom_tools ()
    in
    List.iteri
      (fun i payload ->
        events_result_s (label ^ "-" ^ string_of_int i) (P.step parser payload))
      payloads;
    out (label ^ " finished " ^ b01 parser.finished)
  in
  run_steps "xt-index-shapes"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":-1,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0.9,\"id\":\"c2\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-index-string"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":\"0\",\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-id-name-late"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"\",\"function\":{\"name\":\"\",\"arguments\":\"{\\\"a\\\":\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"1}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-id-name-change"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c2\",\"function\":{\"name\":\"other\",\"arguments\":\"\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-arguments-shapes"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":42}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-function-nonobj"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":\"x\"}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-tool-delta-nonobj"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[42]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-tool-calls-nonarray"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":{}},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xt-args-types"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{\\\"i\\\":1,\\\"f\\\":1.5,\\\"e\\\":1e3,\\\"big\\\":4611686018427387904,\\\"n\\\":null,\\\"b\\\":true,\\\"s\\\":\\\"x\\\",\\\"a\\\":[1,2.5],\\\"o\\\":{\\\"k\\\":-0.0}}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-args-empty"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-args-scalar"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"42\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-args-array"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"[1,2]\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-args-whitespace"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\" { } \"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-sorted-indices"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":2,\"id\":\"c3\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}},{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}},{\"index\":1,\"id\":\"c2\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-noidx-collision"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"c2\",\"function\":{\"name\":\"search\",\"arguments\":\"{}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-noidx-same-id"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{\\\"a\\\":\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"c1\",\"function\":{\"arguments\":\"1}\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-after-finish-name"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"name\":\"search\"}}]}}]}";
    ];
  run_steps "xt-after-finish-args"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{}\"}}]}}]}";
    ];
  run_steps "xt-after-finish-custom"
    [
      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"custom\":{\"input\":\"raw\"}}]}}]}";
    ];
  run_steps "xt-custom-unknown"
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"mystery\",\"input\":\"raw text\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-custom-nonstring"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"patch\",\"input\":42}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-custom-then-function"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"patch\",\"input\":\"raw \"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"more\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-function-then-custom"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"patch\",\"arguments\":\"{\\\"input\\\":\\\"x\\\"}\"}}]}}]}";
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"custom\":{\"input\":\"raw\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-custom-metadata-key" ~metadata_key:"custom-key"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"patch\",\"input\":\"// @options: {\\\"timeout\\\":5}\\nraw\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xt-custom-bad-options"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"patch\",\"input\":\"// @options: notjson\\nraw\"}}]},\"finish_reason\":\"tool_calls\"}]}";
      "[DONE]";
    ];
  run_steps "xs-include-raw-error" ~include_raw:true
    [ "{\"error\":{\"message\":\"bad\"}}" ];
  run_steps "xs-include-raw-invalid" ~include_raw:true [ "not json" ];
  run_steps "xs-include-raw-done" ~include_raw:true
    [
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
    ];
  run_steps "xs-step-after-done"
    [
      "{\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}";
      "[DONE]";
      "{\"choices\":[{\"delta\":{\"content\":\"again\"}}]}";
      "[DONE]";
    ];
  run_steps "xs-pending-no-finish-allowed" ~require_finish_reason:false
    [
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{}\"}}]}}]}";
      "[DONE]";
    ]

let () =
  out "== x parse_sse";
  Provider_error.script_problem := "unknown";
  Provider_error.script_reason := Provider_error.empty_reason;
  let sse_s label ?metadata_key ?require_finish_reason ?include_raw
      ?custom_tools body =
    events_result_s label
      (P.parse_sse ?metadata_key ?require_finish_reason ?include_raw
         ?custom_tools body)
  in
  sse_s "xsse-terminal-type-error"
    "data: {\"type\":\"error\",\"error\":{\"message\":\"boom\"}}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"late\"}}]}\n\n";
  sse_s "xsse-terminal-response-completed"
    "data: {\"type\":\"response.completed\"}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"late\"}}]}\n\n";
  sse_s "xsse-terminal-mention-only"
    "data: {\"choices\":[{\"delta\":{\"content\":\"see \\\"error\\\" here\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "xsse-interaction-completed"
    "data: {\"event_type\":\"interaction.completed\",\"interaction\":{\"status\":\"completed\"}}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"late\"}}]}\n\n";
  sse_s "xsse-interaction-continuation"
    "data: {\"event_type\":\"interaction.completed\",\"interaction\":{\"status\":\"requires_continuation\"}}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "xsse-two-spaces"
    "data:  {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "xsse-unknown-fields"
    "foo: bar\nretry: abc\nid: xyz\ndata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "xsse-done-spaces" "data:  [DONE] \n\n";
  sse_s "xsse-no-finish-allowed" ~require_finish_reason:false
    "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n";
  sse_s "xsse-include-raw-error" ~include_raw:true
    "data: {\"error\":{\"message\":\"boom\"}}\n\n";
  sse_s "xsse-custom"
    ~custom_tools:(P.custom_tools [ freeform_tool ] [ "text" ])
    "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"custom\":{\"name\":\"patch\",\"input\":\"raw\"}}]},\"finish_reason\":\"tool_calls\"}]}\n\ndata: [DONE]\n\n";
  sse_s "xsse-event-error-name"
    "event: error\ndata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
  sse_s "xsse-blank-lines" "\n\n\ndata: [DONE]\n\n\n";
  sse_s "xsse-data-empty-lines"
    "data:\ndata:\ndata: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
