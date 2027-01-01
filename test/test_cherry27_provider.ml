(* opencode 2.7 cherry-pick section 3: provider fixes.
   1. Gemini 429 google.rpc.RetryInfo retryDelay -> retry wait.
   2. Anthropic/Bedrock cache breakpoint counting (top-level
      cache_control counts; non-emitting parts do not spend).
   3. User-configured headers override auth/content-type
      (default shape unchanged when not configured).
   4. MiniMax effort variants on the messages route.
   5. GPT-6.1+ 500k input cap (openai-context-caps).
   Mock upstream on 127.0.0.1 captures wire headers/bodies. *)

open Ocaml_opencode_lib

module T = Provider_transport
module C = Ai_core.Cache_policy

let check name condition =
  if not condition then failwith ("cherry27-provider: " ^ name)

let contains haystack needle = Provider_openai.contains_ci haystack needle

let count_occurrences haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i acc =
    if i + n > h then acc
    else if String.sub haystack i n = needle then go (i + n) (acc + 1)
    else go (i + 1) acc
  in
  go 0 0

(* --- mock upstream --- *)

let start_server capture_path =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt sock Unix.SO_REUSEADDR true;
  Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen sock 8;
  let port =
    match Unix.getsockname sock with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> failwith "getsockname"
  in
  match Unix.fork () with
  | 0 ->
      let respond fd text =
        let rec go pos =
          if pos < String.length text then
            go (pos + Unix.write_substring fd text pos (String.length text - pos))
        in
        go 0
      in
      let read_request fd =
        let buf = Buffer.create 1024 in
        let chunk = Bytes.create 4096 in
        let rec go () =
          let text = Buffer.contents buf in
          let header_end =
            let rec find i =
              if i + 4 <= String.length text && String.sub text i 4 = "\r\n\r\n"
              then Some (i + 4)
              else if i < String.length text then find (i + 1)
              else None
            in
            find 0
          in
          match header_end with
          | Some body_start ->
              let head = String.sub text 0 body_start in
              let length =
                String.split_on_char '\n' head
                |> List.find_map (fun line ->
                       let line = String.lowercase_ascii (String.trim line) in
                       if
                         String.length line > 15
                         && String.sub line 0 15 = "content-length:"
                       then
                         int_of_string_opt
                           (String.trim
                              (String.sub line 15 (String.length line - 15)))
                       else None)
                |> Option.value ~default:0
              in
              if String.length text - body_start >= length then text
              else begin
                let n = Unix.read fd chunk 0 (Bytes.length chunk) in
                if n = 0 then text
                else begin
                  Buffer.add_subbytes buf chunk 0 n;
                  go ()
                end
              end
          | None ->
              let n = Unix.read fd chunk 0 (Bytes.length chunk) in
              if n = 0 then Buffer.contents buf
              else begin
                Buffer.add_subbytes buf chunk 0 n;
                go ()
              end
        in
        go ()
      in
      (try
         while true do
           let fd, _ = Unix.accept sock in
           (try
              let request = read_request fd in
              let oc = open_out capture_path in
              output_string oc request;
              close_out oc;
              if contains request "POST /gemini429 " then
                respond fd
                  ("HTTP/1.1 429 Too Many Requests\r\n"
                   ^ "content-type: application/json\r\n"
                   ^ "connection: close\r\n\r\n"
                   ^ "{\"error\":{\"code\":429,\"message\":\"You exceeded \
                      your current quota, please check your plan and \
                      billing details. Please retry in 12.34s.\",\"status\":\
                      \"RESOURCE_EXHAUSTED\",\"details\":[{\"@type\":\
                      \"type.googleapis.com/google.rpc.RetryInfo\",\
                      \"retryDelay\":\"12.34s\"}]}}")
              else if contains request "POST /gemini429-msg" then
                respond fd
                  ("HTTP/1.1 429 Too Many Requests\r\n"
                   ^ "content-type: application/json\r\n"
                   ^ "connection: close\r\n\r\n"
                   ^ "{\"error\":{\"code\":429,\"message\":\"Quota exceeded \
                      for quota metric. Please retry in 1m5.5s.\",\"status\":\
                      \"RESOURCE_EXHAUSTED\"}}")
              else
                respond fd
                  ("HTTP/1.1 200 OK\r\ncontent-type: application/json\r\n"
                   ^ "connection: close\r\ncontent-length: 2\r\n\r\n{}")
            with _ -> ());
           (try Unix.close fd with _ -> ())
         done
       with _ -> ());
      exit 0
  | pid ->
      Unix.close sock;
      (pid, port)

let read_file path =
  let ic = open_in path in
  let text = really_input_string ic (in_channel_length ic) in
  close_in ic;
  text

let tool name : Provider_openai.tool =
  {
    name;
    description = name;
    input_schema = Message.Object [ ("type", Message.String "object") ];
    async_ = None;
    native = None;
    freeform = None;
  }

let hint = { C.ttl = None }

let () =
  let capture = Filename.temp_file "cherry27-capture-" ".txt" in
  let pid, port = start_server capture in
  let url path = Printf.sprintf "http://127.0.0.1:%d%s" port path in
  Fun.protect
    ~finally:(fun () ->
      (try Unix.kill pid Sys.sigkill with _ -> ());
      (try ignore (Unix.waitpid [] pid) with _ -> ());
      (try Unix.unlink capture with _ -> ()))
    (fun () ->
      (* 1. Gemini 429 RetryInfo: no retry-after header, body only. *)
      (match
         T.send_collect
           (T.make_request ~url:(url "/gemini429") ~body:"{}"
              ~auth:(T.api_key ~header:"x-goog-api-key" "test-key") ())
       with
       | Ok _ -> failwith "gemini429 unexpectedly ok"
       | Error e ->
           check "gemini RetryInfo retry_after_ms" (e.retry_after_ms = Some 12_340);
           check "gemini RetryInfo retryable" e.retryable;
           check "gemini RetryInfo delay raises gap"
             (T.retry_delay_ms ~attempt:1 e = Some 12_340));
      (* message-only form: Please retry in 1m5.5s *)
      (match
         T.send_collect
           (T.make_request ~url:(url "/gemini429-msg") ~body:"{}"
              ~auth:(T.api_key ~header:"x-goog-api-key" "test-key") ())
       with
       | Ok _ -> failwith "gemini429-msg unexpectedly ok"
       | Error e ->
           check "gemini retry-in message" (e.retry_after_ms = Some 65_500));
      (* header still wins over body when both present *)
      let e =
        T.error_of_response ~url:(url "/gemini429") ~status:429
          ~headers:[ ("retry-after", "3") ]
          "{\"error\":{\"message\":\"Please retry in 12s\",\"details\":[{\"@type\":\"type.googleapis.com/google.rpc.RetryInfo\",\"retryDelay\":\"12s\"}]}}"
      in
      check "retry-after header wins" (e.retry_after_ms = Some 3_000);
      (* quota wording + RetryInfo: a per-minute throttle, retryable *)
      let e =
        T.error_of_response ~url:(url "/gemini429") ~status:429 ~headers:[]
          "{\"error\":{\"code\":429,\"message\":\"Quota exceeded for quota metric. Please retry in 12s.\",\"status\":\"RESOURCE_EXHAUSTED\",\"details\":[{\"@type\":\"type.googleapis.com/google.rpc.RetryInfo\",\"retryDelay\":\"12s\"}]}}"
      in
      check "gemini quota+RetryInfo is rate-limit"
        (e.problem = "rate-limit" && e.retryable
         && e.retry_after_ms = Some 12_000
         && T.retry_delay_ms ~attempt:1 e = Some 12_000);
      (* a reset hours away stays quota/terminal *)
      let e =
        T.error_of_response ~url:(url "/gemini429") ~status:429 ~headers:[]
          "{\"error\":{\"code\":429,\"message\":\"Quota exceeded. Please retry in 5h.\",\"status\":\"RESOURCE_EXHAUSTED\",\"details\":[{\"@type\":\"type.googleapis.com/google.rpc.RetryInfo\",\"retryDelay\":\"18000s\"}]}}"
      in
      check "gemini long RetryInfo stays quota"
        (e.problem = "quota" && not e.retryable);

      (* 3. custom headers override auth + content-type on the wire *)
      (match
         T.send_collect
           (T.make_request ~url:(url "/capture") ~body:"{}"
              ~headers:[ ("anthropic-version", "2023-06-01") ]
              ~override_headers:
                [
                  ("Authorization", "CustomToken abc123");
                  ("Content-Type", "application/vnd.custom+json");
                ]
              ~auth:(T.openai_auth "test-key") ())
       with
       | Ok _ -> ()
       | Error e -> failwith ("capture: " ^ e.message));
      let captured = read_file capture in
      check "override authorization on wire"
        (contains captured "authorization: CustomToken abc123");
      check "override content-type on wire"
        (contains captured "content-type: application/vnd.custom+json");
      check "no duplicate authorization"
        (count_occurrences (String.lowercase_ascii captured) "authorization:" = 1);
      (* default shape unchanged without override_headers *)
      (match
         T.send_collect
           (T.make_request ~url:(url "/capture") ~body:"{}"
              ~auth:(T.openai_auth "test-key") ())
       with
       | Ok _ -> ()
       | Error e -> failwith ("capture default: " ^ e.message));
      let captured = read_file capture in
      check "default authorization shape"
        (contains captured "authorization:" && contains captured "test-key");
      check "default content-type shape"
        (contains captured "content-type: application/json");
      (* override_headers_of picks only auth/content-type names *)
      check "override filter"
        (T.override_headers_of ~auth:(T.anthropic_auth "k")
           [
             ("x-api-key", "mine");
             ("content-type", "text/plain");
             ("x-custom", "keep-in-headers");
             ("authorization", "CustomToken abc123");
           ]
         = [
             ("x-api-key", "mine");
             ("content-type", "text/plain");
             ("authorization", "CustomToken abc123");
           ]);

      (* 2a. Anthropic: top-level cache_control counts as one of 4.
         Manual hints on 2 tools + 2 system + tail: with top-level,
         only 3 inline markers survive (tools, then system). *)
      let anthropic_manual =
        {
          C.tool_hints = [ (0, hint); (1, hint) ];
          system_hints = [ (0, hint); (1, hint) ];
          message_hints = [ ((0, 0), hint) ];
        }
      in
      let anthropic_req cache_control =
        {
          (Provider_anthropic.default_request ~model:"claude-sonnet-4-5"
             [ Provider_anthropic.User "tail" ])
          with
          Provider_anthropic.system = [ "base"; "project" ];
          tools = [ tool "read"; tool "edit" ];
          cache = Some C.None_policy;
          cache_manual = anthropic_manual;
          cache_control;
        }
      in
      let body_text body = Provider_openai.json_to_string body in
      let inline_markers body =
        count_occurrences (body_text body) "\"cache_control\":{\"type\":\"ephemeral\"}"
      in
      let body =
        Provider_anthropic.body
          (anthropic_req
             (Some
                (Message.Object
                   [ ("type", Message.String "ephemeral") ])))
      in
      check "anthropic top-level counts"
        (inline_markers body = 4
         && not (contains (body_text body) "\"text\":\"project\",\"cache_control\""));
      let body = Provider_anthropic.body (anthropic_req None) in
      check "anthropic no top-level keeps 4"
        (inline_markers body = 4
         && contains (body_text body) "\"text\":\"project\",\"cache_control\"");
      (* 2b. Anthropic: Assistant_content text emits its marker;
         hosted/compaction parts do not spend the budget. *)
      let body =
        Provider_anthropic.body
          {
            (Provider_anthropic.default_request ~model:"claude-sonnet-4-5"
               [
                 Provider_anthropic.Assistant_hosted
                   {
                     calls =
                       [
                         {
                           Provider_openai.id = "srv1";
                           name = "web_search";
                           input = Message.Object [];
                           native = None;
                         };
                       ];
                     results = [ ("srv1", "web_search", Message.Object []) ];
                   };
                 Provider_anthropic.Assistant_content
                   [ Ai_core.Content_part.Text "answer" ];
                 Provider_anthropic.User "tail";
               ])
            with
            Provider_anthropic.cache = Some C.None_policy;
            cache_manual =
              {
                C.empty_manual with
                message_hints =
                  [ ((0, 0), hint); ((0, 1), hint); ((1, 0), hint); ((2, 0), hint) ];
              };
          }
      in
      check "anthropic hosted does not spend, content emits"
        (inline_markers body = 2);
      (* 2c. Bedrock: Assistant_content emits cachePoint; blank user
         text neither spends nor emits a lone cachePoint. *)
      let bedrock_body =
        Provider_bedrock.body
          {
            (Provider_bedrock.default_request
               ~model:"anthropic.claude-sonnet-4-5-v1:0"
               [
                 Provider_bedrock.User_content
                   [ Ai_core.Content_part.Text "   " ];
                 Provider_bedrock.Assistant_content
                   [ Ai_core.Content_part.Text "answer" ];
                 Provider_bedrock.User "tail";
               ])
            with
            Provider_bedrock.cache = Some C.None_policy;
            cache_manual =
              {
                C.empty_manual with
                message_hints = [ ((0, 0), hint); ((1, 0), hint); ((2, 0), hint) ];
              };
          }
      in
      check "bedrock cachePoint count"
        (count_occurrences (body_text bedrock_body) "\"cachePoint\"" = 2);
      (* send both bodies to the mock upstream: wire carries them *)
      List.iter
        (fun body ->
          match
            T.send_collect
              (T.make_request ~url:(url "/capture")
                 ~body:(body_text body) ~auth:(T.anthropic_auth "test-key") ())
          with
          | Ok _ -> ()
          | Error e -> failwith ("body capture: " ^ e.message))
        [ body; bedrock_body ];
      check "bedrock body on wire"
        (contains (read_file capture) "\"cachePoint\"");

      (* 4. MiniMax effort variants (messages route) *)
      let minimax_model : Variant.model =
        {
          provider_id = "minimax";
          id = "MiniMax-M3";
          model_id = Some "MiniMax-M3";
          package = Some "@opencode/ai/providers/minimax/messages";
          limit_output = 128_000;
        }
      in
      let variants =
        Variant.resolve
          ~supports:[ Variant.Effort (Some [ "none"; "low"; "high" ]) ]
          minimax_model
      in
      let variant_json =
        variants
        |> List.map (fun (v : Variant.variant) ->
               Json.Object
                 ([ ("id", Json.String v.id) ]
                  @ (match v.settings with
                     | Some settings -> [ ("settings", settings) ]
                     | None -> [])
                  @ match v.body with
                    | Some body -> [ ("body", body) ]
                    | None -> []))
        |> fun items -> Json.to_string (Json.Array items)
      in
      check "minimax effort variants"
        (variant_json
         = "[{\"id\":\"none\",\"settings\":{\"thinking\":{\"type\":\"disabled\"}}},\
            {\"id\":\"low\",\"settings\":{\"effort\":\"low\",\"thinking\":{\"type\":\"adaptive\"}}},\
            {\"id\":\"high\",\"settings\":{\"effort\":\"high\",\"thinking\":{\"type\":\"adaptive\"}}}]");
      (* toggle-only support keeps the toggle pair; M2 stays empty *)
      check "minimax toggle variants"
        (List.map (fun (v : Variant.variant) -> v.id)
           (Variant.resolve ~supports:[ Variant.Toggle ] minimax_model)
         = [ "none"; "thinking" ]);
      check "minimax m2 no variants"
        (Variant.resolve
           ~supports:[ Variant.Effort (Some [ "low"; "high" ]) ]
           { minimax_model with id = "MiniMax-M2.1"; model_id = Some "MiniMax-M2.1" }
         = []);

      (* 5. GPT-6.1 500k cap *)
      let model id ~context ~input ~output ~cost : Models_catalog.model_info =
        {
          (Models_catalog.empty_model "openai" id) with
          Models_catalog.limit_context = context;
          limit_input = input;
          limit_output = output;
          cost;
          family = Some "gpt";
        }
      in
      let tier_cost size input =
        {
          Models_catalog.tier_size = size;
          input;
          output = input *. 4.;
          cache_read = 0.;
          cache_write = 0.;
        }
      in
      let catalog : Models_catalog.catalog =
        [
          {
            Models_catalog.provider = Models_catalog.empty_provider "openai";
            models =
              [
                model "gpt-6.1-sol" ~context:1_050_000 ~input:(Some 922_000)
                  ~output:128_000 ~cost:[ tier_cost None 5. ];
                model "gpt-6-sol" ~context:1_050_000 ~input:(Some 922_000)
                  ~output:128_000 ~cost:[ tier_cost None 5. ];
                model "gpt-6.1-astra" ~context:1_050_000 ~input:(Some 922_000)
                  ~output:128_000 ~cost:[ tier_cost None 5. ];
                model "gpt-5.5" ~context:1_050_000 ~input:(Some 922_000)
                  ~output:128_000
                  ~cost:[ tier_cost None 5.; tier_cost (Some 272_000) 10. ];
              ];
            environment = [];
          };
          {
            Models_catalog.provider = Models_catalog.empty_provider "openrouter";
            models =
              [
                {
                  (model "openai/gpt-6.1-sol" ~context:1_050_000
                     ~input:(Some 922_000) ~output:128_000
                     ~cost:[ tier_cost None 5.; tier_cost (Some 272_000) 10. ])
                  with
                  Models_catalog.provider_id = "openrouter";
                };
              ];
            environment = [];
          };
        ]
      in
      let limits catalog provider id =
        let snapshot =
          List.find
            (fun (s : Models_catalog.snapshot) -> s.provider.id = provider)
            catalog
        in
        let m =
          List.find (fun (m : Models_catalog.model_info) -> m.id = id)
            snapshot.models
        in
        (m.limit_input, m.limit_context)
      in
      (* signed in with ChatGPT: 6.1 -> 500k, 6.0/astra -> 272k *)
      let capped = Models_catalog.openai_context_caps ~signed_in:true catalog in
      check "gpt-6.1 signed-in 500k"
        (limits capped "openai" "gpt-6.1-sol" = (Some 500_000, 628_000));
      check "gpt-6.0 signed-in 272k"
        (limits capped "openai" "gpt-6-sol" = (Some 272_000, 400_000));
      check "gpt-6.1-astra signed-in 272k"
        (limits capped "openai" "gpt-6.1-astra" = (Some 272_000, 400_000));
      (* direct API key: sol/terra still 500k/272k by version;
         other openai models fall to the price-tier rule *)
      let capped = Models_catalog.openai_context_caps ~signed_in:false catalog in
      check "gpt-6.1-sol api-key 500k"
        (limits capped "openai" "gpt-6.1-sol" = (Some 500_000, 628_000));
      check "gpt-5.5 tier cap"
        (limits capped "openai" "gpt-5.5" = (Some 272_000, 400_000));
      check "gpt via openrouter tier cap"
        (limits capped "openrouter" "openai/gpt-6.1-sol"
         = (Some 272_000, 400_000));
      print_endline "cherry27-provider ok")
