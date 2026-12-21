(* Differential oracle main for runner_provider: mirrors
   runner_provider_harness.sla case by case. *)

let esc s =
  let b = Buffer.create (String.length s + 8) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if c = '\\' then Buffer.add_string b "\\\\"
      else if c = '\n' then Buffer.add_string b "\\n"
      else if c = '\r' then Buffer.add_string b "\\r"
      else if c = '\t' then Buffer.add_string b "\\t"
      else if code < 32 || code >= 127 then
        Buffer.add_string b (Printf.sprintf "\\x%02x" code)
      else Buffer.add_char b c)
    s;
  Buffer.contents b

let opt_s = function None -> "-" | Some s -> esc s
let opt_i = function None -> "-" | Some i -> string_of_int i
let opt_b = function None -> "-" | Some b -> string_of_bool b
let json_s j = esc (Provider_openai.json_to_string j)
let opt_json_s = function None -> "-" | Some j -> json_s j
let jsont_s j = json_s (Runner_provider.message_json_of_json j)
let opt_jsont_s = function None -> "-" | Some j -> jsont_s j

let pairs_s pairs =
  String.concat ";" (List.map (fun (k, v) -> esc k ^ "=" ^ esc v) pairs)

let native_s = function
  | None -> "-"
  | Some pairs ->
      String.concat ";" (List.map (fun (k, v) -> esc k ^ "=" ^ json_s v) pairs)

let f_s f = Provider_openai.json_to_string (Message.Float f)
let opt_f = function None -> "-" | Some f -> f_s f

let usage_s = function
  | None -> "-"
  | Some (u : Turn.usage) ->
      String.concat ","
        [ opt_f u.contextTokens; opt_f u.inputTokens; opt_f u.outputTokens;
          opt_f u.nonCachedInputTokens; opt_f u.cacheReadInputTokens;
          opt_f u.cacheWriteInputTokens; opt_f u.reasoningTokens;
          opt_f u.totalTokens; opt_f u.cost_usd; opt_s u.cost_source ]

let finish_s (fd : Turn.finish_details) =
  Turn.finish_reason_to_string fd.reason ^ "," ^ opt_s fd.detail ^ ","
  ^ opt_s fd.raw

let event_s = function
  | Turn.Step_start { index } -> "EV step_start " ^ string_of_int index
  | Turn.Text_start { id; native } ->
      "EV text_start " ^ esc id ^ " native=" ^ native_s native
  | Turn.Text_delta { id; text; native } ->
      "EV text_delta " ^ esc id ^ " " ^ esc text ^ " native=" ^ native_s native
  | Turn.Text_end { id; text; native } ->
      "EV text_end " ^ esc id ^ " " ^ opt_s text ^ " native=" ^ native_s native
  | Turn.Reasoning_start { id; native } ->
      "EV reasoning_start " ^ esc id ^ " native=" ^ native_s native
  | Turn.Reasoning_delta { id; text; native } ->
      "EV reasoning_delta " ^ esc id ^ " " ^ esc text ^ " native="
      ^ native_s native
  | Turn.Reasoning_end { id; text; native } ->
      "EV reasoning_end " ^ esc id ^ " " ^ opt_s text ^ " native="
      ^ native_s native
  | Turn.Tool_input_start { id; name; namespace; providerExecuted; native } ->
      "EV ti_start " ^ esc id ^ " " ^ esc name ^ " ns=" ^ opt_s namespace
      ^ " pe=" ^ opt_b providerExecuted ^ " native=" ^ native_s native
  | Turn.Tool_input_delta { id; name; namespace; text } ->
      "EV ti_delta " ^ esc id ^ " " ^ esc name ^ " ns=" ^ opt_s namespace
      ^ " " ^ esc text
  | Turn.Tool_input_end { id; name; namespace; native } ->
      "EV ti_end " ^ esc id ^ " " ^ esc name ^ " ns=" ^ opt_s namespace
      ^ " native=" ^ native_s native
  | Turn.Tool_input_error { id; name; namespace; raw } ->
      "EV ti_error " ^ esc id ^ " " ^ esc name ^ " ns=" ^ opt_s namespace
      ^ " " ^ esc raw
  | Turn.Tool_call { id; name; namespace; input; providerExecuted; native } ->
      "EV tool_call " ^ esc id ^ " " ^ esc name ^ " ns=" ^ opt_s namespace
      ^ " pe=" ^ opt_b providerExecuted ^ " input=" ^ json_s input
      ^ " native=" ^ native_s native
  | Turn.Tool_result { id; name; namespace; result; providerExecuted; native;
      metadata } ->
      "EV tool_result " ^ esc id ^ " " ^ esc name ^ " ns=" ^ opt_s namespace
      ^ " pe=" ^ opt_b providerExecuted ^ " result=" ^ json_s result
      ^ " native=" ^ native_s native ^ " meta="
      ^ (match metadata with
         | None -> "-"
         | Some pairs ->
             String.concat ";"
               (List.map (fun (k, v) -> esc k ^ "=" ^ json_s v) pairs))
  | Turn.Tool_progress { id; metadata } ->
      "EV tool_progress " ^ esc id ^ " meta="
      ^ String.concat ";"
          (List.map (fun (k, v) -> esc k ^ "=" ^ json_s v) metadata)
  | Turn.Step_finish { index; finish; usage; native } ->
      "EV step_finish " ^ string_of_int index ^ " finish=" ^ finish_s finish
      ^ " usage=" ^ usage_s usage ^ " native=" ^ native_s native
  | Turn.Finish { finish; usage; native } ->
      "EV finish finish=" ^ finish_s finish ^ " usage=" ^ usage_s usage
      ^ " native=" ^ native_s native
  | Turn.Compaction { provider; id; representation } ->
      "EV compaction " ^ esc provider ^ " " ^ opt_s id ^ " repr="
      ^ (match representation with
         | Turn.Encrypted s -> "enc:" ^ esc s
         | Turn.Summary s -> "sum:" ^ opt_s s)
  | Turn.Raw j -> "EV raw " ^ json_s j

let http_s = function
  | None -> "-"
  | Some (h : Provider_error.http_context) ->
      esc h.url ^ "|" ^ string_of_int h.status ^ "|" ^ pairs_s h.headers

let err_s (e : Session_runner.provider_error) =
  "ERR type=" ^ esc e.error.type_ ^ " msg=" ^ esc e.error.message
  ^ " status=" ^ opt_i e.error.status ^ " rafter=" ^ opt_i e.error.retryAfterMs
  ^ " retry=" ^ string_of_bool e.retryable ^ " code=" ^ opt_s e.code
  ^ " body=" ^ opt_s e.body ^ " raw=" ^ opt_s e.raw_message ^ " delivery="
  ^ opt_s e.delivery ^ " http=" ^ http_s e.http

let auth_s = function
  | Provider_transport.No_auth -> "none"
  | Provider_transport.Bearer key -> "bearer:" ^ esc key
  | Provider_transport.Header (name, value) ->
      "header:" ^ esc name ^ "=" ^ esc value
  | Provider_transport.Api_key { header; prefix; key } ->
      "apikey:" ^ esc header ^ ":" ^ esc prefix ^ ":" ^ esc key

let source_s = function
  | Runner_provider.Stored_credential id -> "stored:" ^ esc id
  | Runner_provider.Environment name -> "env:" ^ esc name
  | Runner_provider.Configured_settings -> "configured"
  | Runner_provider.Keyless -> "keyless"
  | Runner_provider.Identity_token id -> "identity:" ^ esc id

let route_s = function
  | Runner_provider.Openai_chat -> "openai"
  | Runner_provider.Anthropic_messages -> "anthropic"
  | Runner_provider.Mistral_chat -> "mistral"
  | Runner_provider.Cohere_chat -> "cohere"
  | Runner_provider.Alibaba_chat -> "alibaba_chat"
  | Runner_provider.Alibaba_messages -> "alibaba_messages"

let timeouts_s (t : Provider_transport.timeouts) =
  opt_i t.total_ms ^ "," ^ opt_i t.headers_ms ^ "," ^ opt_i t.chunk_ms

let resolved_s (r : Runner_provider.resolved) =
  "RES provider=" ^ esc r.snapshot.provider.id ^ " model=" ^ esc r.model.id
  ^ " variant="
  ^ (match r.variant with None -> "-" | Some v -> esc v.id)
  ^ " package=" ^ esc r.package ^ " route=" ^ route_s r.route ^ " base="
  ^ esc r.base_url ^ " url=" ^ esc r.url ^ " auth=" ^ auth_s r.auth
  ^ " source=" ^ source_s r.auth_source ^ " cred=" ^ opt_s r.credential_id
  ^ " settings=" ^ opt_jsont_s r.settings ^ " headers=" ^ pairs_s r.headers
  ^ " overlay=" ^ opt_jsont_s r.body_overlay ^ " timeouts="
  ^ timeouts_s r.timeouts

let prepared_s (resolved, (req : Provider_transport.request)) =
  resolved_s resolved ^ "\nREQ url=" ^ esc req.url ^ " body=" ^ esc req.body
  ^ " headers=" ^ pairs_s req.headers ^ " auth=" ^ auth_s req.auth
  ^ " timeouts=" ^ timeouts_s req.timeouts ^ " curl=" ^ esc req.curl_path
  ^ " method=" ^ esc req.method_ ^ " ct=" ^ esc req.content_type ^ " enc="
  ^ (match req.encoding with
     | None -> "-"
     | Some e -> Ai_core.Request_encoding.to_string e)

let freeform_s = function
  | None -> "-"
  | Some (Ai_freeform.Text field) -> "text:" ^ opt_s field
  | Some (Ai_freeform.Lark { grammar; field }) ->
      "lark:" ^ esc grammar ^ ":" ^ opt_s field
  | Some (Ai_freeform.Regex { pattern; field }) ->
      "regex:" ^ esc pattern ^ ":" ^ opt_s field

let tool_s (t : Provider_openai.tool) =
  "T " ^ esc t.name ^ "|" ^ esc t.description ^ "|" ^ json_s t.input_schema
  ^ "|" ^ opt_b t.async_ ^ "|" ^ opt_json_s t.native ^ "|"
  ^ freeform_s t.freeform

let print s = print_endline s

(* ---------- builders ---------- *)

let ses = "ses_" ^ String.make 64 'a'
let ses_media = "ses_" ^ String.make 64 'b'

let jparse s = Json.parse_exn s
let mjparse s = Runner_provider.message_json_of_json (jparse s)

let mk_provider id package ?settings ?headers ?body ?activation ?identity () :
    Models_catalog.provider_info =
  { (Models_catalog.empty_provider id) with
    package; settings; headers; body;
    activation = Option.value activation ~default:Models_catalog.Auto;
    identity }

let mk_model pid id ?package ?settings ?headers ?body ?variants
    ?limit_context ?limit_input ?limit_output ?cost ?capabilities () :
    Models_catalog.model_info =
  let m = Models_catalog.empty_model pid id in
  { m with
    package; settings; headers; body;
    variants = Option.value variants ~default:[];
    limit_context = Option.value limit_context ~default:m.limit_context;
    limit_input;
    limit_output = Option.value limit_output ~default:m.limit_output;
    cost = Option.value cost ~default:[];
    capabilities = Option.value capabilities ~default:m.capabilities }

let mk_snapshot provider models : Models_catalog.snapshot =
  { provider; models; environment = [] }

let mref pid id ?variant () : Message.model_ref =
  { id; providerID = pid; variant }

let mk_agent ?model ?settings ?headers ?body ?system () : Agent.info =
  { id = "build"; name = "build";
    model =
      Option.map
        (fun (m : Message.model_ref) ->
          { Model_ref.provider_id = m.providerID; model_id = m.id;
            variant = m.variant })
        model;
    request =
      { settings = Option.value settings ~default:(Json.Object []);
        headers = Option.value headers ~default:[];
        body = Option.value body ~default:(Json.Object []) };
    system; instructions = None; description = None; mode = Agent.Primary;
    hidden = false; color = None; steps = None; permissions = [] }

let mk_request ?session_id ?model ?system ?history agent :
    Session_runner.request =
  let default_model =
    match agent.Agent.model with
    | Some m ->
        { Message.id = m.Model_ref.model_id;
          providerID = m.Model_ref.provider_id; variant = m.Model_ref.variant }
    | None -> mref "openai" "m1" ()
  in
  { session_id = Option.value session_id ~default:ses; agent;
    model = Option.value model ~default:default_model;
    step = 0; attempt = 0; last_step = false;
    system = Option.value system ~default:[ "You are helpful." ];
    history = Option.value history ~default:[] }

let on_event_count = ref 0
let cb_count = ref 0

let mk_config catalog ?(env = []) ?credentials ?tools ?request_kind
    ?output_cap ?catalog_state ?on_catalog_state ?catalog_state_on_change
    ?attachment_paths ?config_entries ?identity_service ?oauth_env
    ?persist_credential ?parent_session_id ?project_id () =
  let credentials =
    Option.value credentials ~default:(Credential.create_store ())
  in
  Runner_provider.create ~catalog ~credentials
    ~getenv:(fun k -> List.assoc_opt k env)
    ?tools ?request_kind ?output_cap
    ~on_event:(fun _ -> incr on_event_count)
    ?catalog_state ?on_catalog_state ?catalog_state_on_change
    ?attachment_paths ?config_entries ?identity_service ?oauth_env
    ?persist_credential ?parent_session_id ?project_id ()

let hist_std (model : Message.model_ref) : Message.t list =
  [ Message.user "Hello";
    Message.assistant ~agent:"build" ~model
      [ Message.Reasoning
          { text = "Let me think.";
            native = Some [ ("signature", Message.String "sig123") ];
            time_created = None; time_completed = None };
        Message.Text { text = "Reading the file."; native = None };
        Message.Tool
          { id = "call1"; name = "read"; executed = None; native = None;
            state =
              Message.Completed
                { input = [ ("path", Message.String "/tmp/x.txt") ];
                  content = [ Message.ToolText { text = "file body" } ];
                  metadata = None };
            time_created = 0L; time_ran = None; time_completed = None };
        Message.Tool
          { id = "call2"; name = "shell"; executed = None; native = None;
            state =
              Message.Error
                { input = [ ("command", Message.String "ls") ];
                  error =
                    { type_ = "tool.error"; message = "boom"; status = None;
                      retryAfterMs = None };
                  content = None; metadata = None };
            time_created = 0L; time_ran = None; time_completed = None } ];
    Message.user
      ~files:
        [ mjparse "{\"mime\":\"image/png\",\"data\":\"aGVsbG8=\",\"name\":\"pic.png\"}" ]
      "Look at this";
    Message.system "System note.";
    Message.synthetic "Synthetic note.";
    Message.model_selected ~previous:model { model with variant = Some "high" };
    Message.skill ~skill:"s1" ~name:"Skill One" "skill body text";
    Message.shell ~shellID:"sh1" ~command:"ls -la" ~status:"exited" ~exit:0.0
      ~output:
        { Message.output = "ls out"; cursor = 0; size = 6; truncated = false }
      ();
    Message.location_switched
      { Message.directory = "/work/dir"; workspaceID = None } ]

let hist_simple : Message.t list = [ Message.user "Hello there" ]

let hist_images n : Message.t list =
  let files =
    List.init n (fun i ->
        mjparse
          (Printf.sprintf
             "{\"mime\":\"image/png\",\"data\":\"aGVsbG8=\",\"name\":\"pic%d.png\"}"
             i))
  in
  [ Message.user ~files "images here" ]

let catalog_openai () =
  [ mk_snapshot
      (mk_provider "openai" "@opencode/ai/providers/openai/chat"
         ~settings:(jparse "{\"apiKey\":\"sk-openai\"}") ())
      [ mk_model "openai" "m1" () ] ]

let catalog_anthropic () =
  [ mk_snapshot
      (mk_provider "anthropic" "@opencode/ai/providers/anthropic"
         ~settings:(jparse "{\"apiKey\":\"sk-ant\"}") ())
      [ mk_model "anthropic" "m1" () ] ]

let catalog_mistral () =
  [ mk_snapshot
      (mk_provider "mistral" "@opencode/ai/providers/mistral"
         ~settings:(jparse "{\"apiKey\":\"sk-mistral\"}") ())
      [ mk_model "mistral" "m1" () ] ]

let catalog_cohere () =
  [ mk_snapshot
      (mk_provider "cohere" "@opencode/ai/providers/cohere"
         ~settings:(jparse "{\"apiKey\":\"sk-cohere\"}") ())
      [ mk_model "cohere" "m1" () ] ]

let catalog_alibaba_chat () =
  [ mk_snapshot
      (mk_provider "alibaba" "@opencode/ai/providers/alibaba/chat"
         ~settings:(jparse "{\"apiKey\":\"sk-ali\",\"region\":\"ap-southeast-1\"}")
         ())
      [ mk_model "alibaba" "m1" () ] ]

let catalog_alibaba_messages () =
  [ mk_snapshot
      (mk_provider "alibaba" "@opencode/ai/providers/alibaba/messages"
         ~settings:(jparse "{\"apiKey\":\"sk-ali\",\"region\":\"cn-beijing\"}")
         ())
      [ mk_model "alibaba" "m1" () ] ]

let resolve_case name config request =
  print ("CASE " ^ name);
  match Runner_provider.resolve config request with
  | Ok r -> print (resolved_s r)
  | Error e -> print (err_s e)

let prepare_case name config request =
  print ("CASE " ^ name);
  match Runner_provider.prepare config request with
  | Ok p -> print (prepared_s p)
  | Error e -> print (err_s e)

let stream_case name config request =
  print ("CASE " ^ name);
  on_event_count := 0;
  cb_count := 0;
  match
    Runner_provider.stream ~on_event:(fun _ -> incr cb_count) config request
  with
  | Ok events ->
      print
        (Printf.sprintf "STREAM ok n=%d on=%d cb=%d" (List.length events)
           !on_event_count !cb_count);
      List.iter (fun e -> print (event_s e)) events
  | Error e ->
      print
        (Printf.sprintf "STREAM err on=%d cb=%d" !on_event_count !cb_count);
      print (err_s e)

let set_script chunks ?info ?error () =
  Provider_transport.script :=
    { chunks;
      info =
        (match info with
         | Some _ as i -> i
         | None ->
             Some
               { Provider_transport.status = 200;
                 headers = [ ("content-type", "text/event-stream") ] });
      error }

(* ---------- cases ---------- *)

let cases_schemas () =
  print "CASE schemas";
  List.iter
    (fun (name, schema) -> print ("S " ^ esc name ^ " " ^ json_s schema))
    Runner_provider.tool_schemas;
  List.iter
    (fun (name, schema) -> print ("O " ^ esc name ^ " " ^ json_s schema))
    Runner_provider.tool_output_schemas

let cases_model_tools () =
  let run name tools =
    print ("CASE mt_" ^ name);
    List.iter (fun t -> print (tool_s t)) tools
  in
  run "defaults" (Runner_provider.model_tools ());
  run "flags"
    (Runner_provider.model_tools ~wait:true ~todo_enabled:true ~websearch:true
       ~env_secrets:true ~image:true ~video:true ~machines:true ~decision:true
       ());
  run "execute_denied" (Runner_provider.model_tools ~execute_denied:true ());
  run "full"
    (Runner_provider.model_tools
       ~mode:{ Codemode.full = true; agents = true; repl = false;
               subagent = true }
       ~wait:true ());
  run "hidden_denied"
    (Runner_provider.model_tools ~hidden:[ "read"; "shell" ]
       ~denied_actions:[ "edit" ] ());
  run "simulated"
    (Runner_provider.model_tools
       ~simulated:
         [ ( "sim_tool", "Simulated tool",
             mjparse "{\"type\":\"object\",\"properties\":{\"x\":{\"type\":\"string\"}},\"required\":[\"x\"]}",
             Some (mjparse "{\"type\":\"object\",\"properties\":{\"y\":{\"type\":\"number\"}}}"),
             "sim", true, "sim.tool" ) ]
       ());
  run "simulated_denied"
    (Runner_provider.model_tools ~execute_denied:true
       ~simulated:
         [ ( "sim_tool", "Simulated tool",
             mjparse "{\"type\":\"object\",\"properties\":{}}", None, "sim",
             true, "sim.tool" ) ]
       ());
  run "structured"
    (Runner_provider.model_tools
       ~structured_schema:
         (mjparse "{\"type\":\"object\",\"properties\":{\"answer\":{\"type\":\"string\"}},\"required\":[\"answer\"]}")
       ());
  run "shell_join"
    (Runner_provider.model_tools ~subagent_join:true
       ~codemode_shell_timeout:true ~shell_name:"zsh" ());
  run "no_delegate" (Runner_provider.model_tools ~delegate:false ())

let cases_resolve () =
  resolve_case "res_openai" (mk_config (catalog_openai ()) ())
    (mk_request (mk_agent ~model:(mref "openai" "m1" ()) ()));
  let creds = Credential.create_store () in
  let _ =
    Credential.create creds ~id:"cred1" ~integration_id:"anthropic"
      (Credential.Key { key = "sk-stored"; metadata = None })
  in
  resolve_case "res_anthropic_stored"
    (mk_config
       [ mk_snapshot
           (mk_provider "anthropic" "@opencode/ai/providers/anthropic" ())
           [ mk_model "anthropic" "m1" () ] ]
       ~credentials:creds ())
    (mk_request (mk_agent ~model:(mref "anthropic" "m1" ()) ()));
  resolve_case "res_mistral_env"
    (mk_config
       [ mk_snapshot
           (mk_provider "mistral" "@opencode/ai/providers/mistral" ())
           [ mk_model "mistral" "m1" () ] ]
       ~env:[ ("MISTRAL_API_KEY", "sk-env") ] ())
    (mk_request (mk_agent ~model:(mref "mistral" "m1" ()) ()));
  resolve_case "res_cohere" (mk_config (catalog_cohere ()) ())
    (mk_request (mk_agent ~model:(mref "cohere" "m1" ()) ()));
  resolve_case "res_alibaba_chat" (mk_config (catalog_alibaba_chat ()) ())
    (mk_request (mk_agent ~model:(mref "alibaba" "m1" ()) ()));
  resolve_case "res_alibaba_messages"
    (mk_config (catalog_alibaba_messages ()) ())
    (mk_request (mk_agent ~model:(mref "alibaba" "m1" ()) ()));
  resolve_case "res_azure"
    (mk_config
       [ mk_snapshot
           (mk_provider "azure" "@opencode/ai/providers/azure/chat"
              ~settings:
                (jparse
                   "{\"apiKey\":\"sk-azure\",\"baseURL\":\"https://res.openai.azure.com\",\"apiVersion\":\"2024-02-01\"}")
              ())
           [ mk_model "azure" "m1" () ] ]
       ())
    (mk_request (mk_agent ~model:(mref "azure" "m1" ()) ()));
  resolve_case "res_opencode_free"
    (mk_config
       [ mk_snapshot
           (mk_provider "opencode" "@opencode/ai/providers/opencode" ())
           [ mk_model "opencode" "free1"
               ~cost:
                 [ { Models_catalog.tier_size = None; input = 0.; output = 0.;
                     cache_read = 0.; cache_write = 0. } ]
               () ] ]
       ())
    (mk_request (mk_agent ~model:(mref "opencode" "free1" ()) ()));
  resolve_case "res_variant"
    (mk_config
       [ mk_snapshot
           (mk_provider "openai" "@opencode/ai/providers/openai/chat"
              ~settings:(jparse "{\"apiKey\":\"sk-openai\"}") ())
           [ mk_model "openai" "m1"
               ~variants:
                 [ { Models_catalog.id = "high";
                     settings = Some (jparse "{\"reasoningEffort\":\"high\"}");
                     headers = None; body = None } ]
               () ] ]
       ())
    (mk_request
       (mk_agent ~model:(mref "openai" "m1" ~variant:"high" ()) ()));
  resolve_case "res_unavailable" (mk_config (catalog_openai ()) ())
    (mk_request ~model:(mref "openai" "nope" ())
       (mk_agent ~model:(mref "openai" "nope" ()) ()));
  resolve_case "res_bad_package"
    (mk_config
       [ mk_snapshot
           (mk_provider "openai" "weird/pkg"
              ~settings:(jparse "{\"apiKey\":\"sk\"}") ())
           [ mk_model "openai" "m1" () ] ]
       ())
    (mk_request (mk_agent ~model:(mref "openai" "m1" ()) ()));
  resolve_case "res_bad_variant" (mk_config (catalog_openai ()) ())
    (mk_request
       (mk_agent ~model:(mref "openai" "m1" ~variant:"ultra" ()) ()));
  let service : Identity.service =
    { get =
        (fun id ->
          if id = "corp" then
            Some (Identity.Command { command_name = "corp-auth"; argv = [] })
          else None);
      token = (fun _ -> Ok "tok123");
      headers = (fun _ -> Ok None) }
  in
  resolve_case "res_identity"
    (mk_config
       [ mk_snapshot
           (mk_provider "openai" "@opencode/ai/providers/openai/chat"
              ~identity:"corp" ())
           [ mk_model "openai" "m1" () ] ]
       ~identity_service:service ())
    (mk_request (mk_agent ~model:(mref "openai" "m1" ()) ()));
  let creds2 = Credential.create_store () in
  let _ =
    Credential.create creds2 ~id:"cred2" ~integration_id:"openai"
      (Credential.OAuth
         { method_id = "browser"; refresh = "r1"; access = "old-token";
           expires = 0; metadata = None })
  in
  let oauth_env : Oauth_exec.env =
    { transport = (fun _ -> Error "unused"); user_agent = "oracle";
      now_ms = (fun () -> 0); sleep_ms = (fun _ -> ());
      getenv = (fun _ -> None);
      save = (fun ~integration_id:_ ~label:_ _ -> Ok ());
      storage_get = (fun _ -> None); storage_set = (fun _ _ -> ());
      active_credential = (fun _ -> None);
      command_of = (fun ~integration_id:_ ~method_id:_ -> None);
      litellm_base_url = None }
  in
  Oauth_exec.script :=
    Ok
      (Some
         (Credential.OAuth
            { method_id = "browser"; refresh = "r2"; access = "new-token";
              expires = 999; metadata = None }));
  resolve_case "res_oauth_refresh"
    (mk_config
       [ mk_snapshot
           (mk_provider "openai" "@opencode/ai/providers/openai/chat" ())
           [ mk_model "openai" "m1" () ] ]
       ~credentials:creds2 ~oauth_env
       ~persist_credential:(fun _ _ -> Ok ()) ())
    (mk_request (mk_agent ~model:(mref "openai" "m1" ()) ()));
  resolve_case "res_oauth_persist_fail"
    (mk_config
       [ mk_snapshot
           (mk_provider "openai" "@opencode/ai/providers/openai/chat" ())
           [ mk_model "openai" "m1" () ] ]
       ~credentials:creds2 ~oauth_env
       ~persist_credential:(fun _ _ -> Error "disk full") ())
    (mk_request (mk_agent ~model:(mref "openai" "m1" ()) ()))

let cases_prepare () =
  let std pid = mk_request ~history:(hist_std (mref pid "m1" ()))
      (mk_agent ~model:(mref pid "m1" ()) ()) in
  prepare_case "prep_openai" (mk_config (catalog_openai ()) ()) (std "openai");
  prepare_case "prep_anthropic" (mk_config (catalog_anthropic ()) ())
    (std "anthropic");
  prepare_case "prep_mistral" (mk_config (catalog_mistral ()) ())
    (std "mistral");
  prepare_case "prep_cohere" (mk_config (catalog_cohere ()) ()) (std "cohere");
  prepare_case "prep_alibaba_chat" (mk_config (catalog_alibaba_chat ()) ())
    (std "alibaba");
  prepare_case "prep_alibaba_messages"
    (mk_config (catalog_alibaba_messages ()) ()) (std "alibaba");
  prepare_case "prep_openai_gen" (mk_config (catalog_openai ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "openai" "m1" ())
          ~settings:
            (jparse
               "{\"temperature\":0.5,\"topP\":0.9,\"maxTokens\":123,\"stop\":[\"END\"],\"seed\":7}")
          ~body:(jparse "{\"model\":\"evil\",\"stream\":false,\"customKey\":1}")
          ()));
  prepare_case "prep_anthropic_thinking" (mk_config (catalog_anthropic ()) ())
    (mk_request ~history:(hist_std (mref "anthropic" "m1" ()))
       (mk_agent ~model:(mref "anthropic" "m1" ())
          ~settings:(jparse "{\"thinking\":{\"type\":\"adaptive\"}}") ()));
  prepare_case "prep_anthropic_thinking_budget"
    (mk_config (catalog_anthropic ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "anthropic" "m1" ())
          ~settings:
            (jparse "{\"thinking\":{\"type\":\"enabled\",\"budget_tokens\":2048}}")
          ()));
  prepare_case "prep_mistral_opts" (mk_config (catalog_mistral ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "mistral" "m1" ())
          ~settings:
            (jparse
               "{\"safePrompt\":true,\"documentImageLimit\":2.5,\"parallelToolCalls\":false,\"reasoningEffort\":\"high\",\"promptMode\":\"reasoning\",\"promptCacheKey\":\"k1\"}")
          ()));
  prepare_case "prep_anthropic_hosted" (mk_config (catalog_anthropic ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "anthropic" "m1" ())
          ~settings:
            (jparse
               "{\"hostedTools\":[{\"type\":\"web_search_20250305\",\"name\":\"web_search\"}]}")
          ()));
  prepare_case "prep_openai_hosted_err" (mk_config (catalog_openai ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "openai" "m1" ())
          ~settings:(jparse "{\"hostedTools\":[{\"type\":\"web_search\"}]}")
          ()));
  prepare_case "prep_cohere_hosted_err" (mk_config (catalog_cohere ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "cohere" "m1" ())
          ~settings:(jparse "{\"hostedTools\":[{\"type\":\"web_search\"}]}")
          ()));
  prepare_case "prep_fitted"
    (mk_config
       [ mk_snapshot
           (mk_provider "openai" "@opencode/ai/providers/openai/chat"
              ~settings:(jparse "{\"apiKey\":\"sk-openai\"}") ())
           [ mk_model "openai" "m1" ~limit_context:2000 ~limit_output:1000 () ] ]
       ())
    (mk_request
       ~history:[ Message.user (String.make 4000 'x') ]
       (mk_agent ~model:(mref "openai" "m1" ()) ()));
  prepare_case "prep_title" (mk_config (catalog_openai ()) ~request_kind:"title" ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "openai" "m1" ()) ()));
  prepare_case "prep_portkey"
    (mk_config
       [ mk_snapshot
           (mk_provider "portkey" "@opencode/ai/providers/openai-compatible"
              ~settings:
                (jparse
                   "{\"apiKey\":\"sk-pk\",\"baseURL\":\"https://api.portkey.ai/v1\"}")
              ())
           [ mk_model "portkey" "m1" () ] ]
       ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "portkey" "m1" ())
          ~headers:[ ("Authorization", "Bearer sk-gw") ] ()))

let cases_attachment () =
  let fixdir =
    match Sys.getenv_opt "FIXDIR" with Some d -> d | None -> "/tmp"
  in
  let hash = String.make 64 'c' in
  let path = fixdir ^ "/blobs/" ^ hash in
  let file =
    mjparse
      (Printf.sprintf "{\"mime\":\"image/png\",\"uri\":\"media:%s\",\"name\":\"blob.png\"}"
         hash)
  in
  prepare_case "prep_attach_scripted" (mk_config (catalog_openai ()) ~attachment_paths:(fun _ -> Some [ (hash, path) ]) ())
    (mk_request ~history:[ Message.user ~files:[ file ] "blob please" ]
       (mk_agent ~model:(mref "openai" "m1" ()) ()));
  prepare_case "prep_attach_default"
    (mk_config (catalog_openai ())
       ~env:[ ("XDG_DATA_HOME", fixdir ^ "/xdg") ]
       ~config_entries:
         [ Config_load.Document
             { path = None;
               info =
                 { Config.extra =
                     [ ( "experimental",
                         Json.Object [ ("media_blob", Json.Bool true) ] ) ] } } ]
       ())
    (mk_request ~history:[ Message.user ~files:[ file ] "blob please" ]
       (mk_agent ~model:(mref "openai" "m1" ()) ()))

let cases_stream () =
  set_script
    [ "data: {\"id\":\"chatcmpl-1\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"Hel\"},\"finish_reason\":null}]}\n\n";
      "data: {\"id\":\"chatcmpl-1\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"lo\"},\"finish_reason\":null}]}\n\n";
      "data: {\"id\":\"chatcmpl-1\",\"choices\":[{\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call9\",\"type\":\"function\",\"function\":{\"name\":\"read\",\"arguments\":\"{\\\"path\\\":\\\"/tmp/y\\\"}\"}}]},\"finish_reason\":null}]}\n\n";
      "data: {\"id\":\"chatcmpl-1\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":5,\"total_tokens\":15}}\n\n";
      "data: [DONE]\n\n" ]
    ();
  stream_case "stream_openai" (mk_config (catalog_openai ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "openai" "m1" ()) ()));
  set_script
    [ "event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg1\",\"model\":\"m1\",\"usage\":{\"input_tokens\":12,\"output_tokens\":1}}}\n\n";
      "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n";
      "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Hi there\"}}\n\n";
      "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n";
      "event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":3}}\n\n";
      "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n" ]
    ();
  stream_case "stream_anthropic" (mk_config (catalog_anthropic ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "anthropic" "m1" ()) ()));
  set_script
    [ "data: {\"id\":\"cmpl-1\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Bonjour\"},\"finish_reason\":null}]}\n\n";
      "data: {\"id\":\"cmpl-1\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2,\"total_tokens\":6}}\n\n";
      "data: [DONE]\n\n" ]
    ();
  stream_case "stream_mistral" (mk_config (catalog_mistral ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "mistral" "m1" ()) ()));
  set_script
    [ "data: {\"type\":\"message-start\",\"id\":\"co1\"}\n\n";
      "data: {\"type\":\"content-delta\",\"index\":0,\"delta\":{\"message\":{\"content\":{\"type\":\"text\",\"text\":\"Hola\"}}}}\n\n";
      "data: {\"type\":\"message-end\",\"delta\":{\"finish_reason\":\"COMPLETE\",\"usage\":{\"tokens\":{\"input_tokens\":3,\"output_tokens\":1}}}}\n\n" ]
    ();
  stream_case "stream_cohere" (mk_config (catalog_cohere ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "cohere" "m1" ()) ()));
  set_script []
    ~error:
      (Provider_transport.make_error ~message:"conn reset" ~problem:"network"
         ~code:"ECONNRESET" ~retryable:true ())
    ();
  stream_case "stream_transport_err" (mk_config (catalog_openai ()) ())
    (mk_request ~history:hist_simple
       (mk_agent ~model:(mref "openai" "m1" ()) ()));
  set_script []
    ~error:
      (Provider_transport.make_error ~message:"max 1 image allowed"
         ~problem:"media-limit" ~retryable:false ())
    ();
  let media_config =
    mk_config
      [ mk_snapshot
          (mk_provider "openai" "@opencode/ai/providers/openai/chat"
             ~settings:(jparse "{\"apiKey\":\"sk-openai\"}") ())
          [ mk_model "openai" "gpt-media" () ] ]
      ()
  in
  let media_req =
    mk_request ~session_id:ses_media ~model:(mref "openai" "gpt-media" ())
      ~history:(hist_images 3)
      (mk_agent ~model:(mref "openai" "gpt-media" ()) ())
  in
  stream_case "stream_media_recovery" media_config media_req;
  prepare_case "prep_media_after" media_config media_req

let cases_errors () =
  let run name (e : Provider_transport.error) =
    print ("CASE " ^ name);
    print (err_s (Runner_provider.error_of_transport e))
  in
  run "err_free_limit"
    (Provider_transport.make_error ~message:"quota exceeded" ~problem:"quota"
       ~status:429 ~body:"{\"type\":\"FreeUsageLimitError\"}" ~retryable:true
       ());
  run "err_budget"
    (Provider_transport.make_error ~message:"budget" ~problem:"quota"
       ~status:429
       ~body:"{\"type\":\"BudgetLimitError\",\"coverage\":\"models\"}"
       ~retryable:true ());
  run "err_go_limit"
    (Provider_transport.make_error ~message:"go limit" ~problem:"quota"
       ~status:429
       ~body:"{\"type\":\"GoUsageLimitError\",\"limitName\":\"weekly\"}"
       ~retryable:true ());
  run "err_unreachable"
    (Provider_transport.make_error ~message:"connect failed" ~problem:"network"
       ~code:"ECONNREFUSED" ~retryable:true
       ~http:
         { Provider_error.url = "https://api.example.com/v1"; status = 0;
           headers = [] }
       ());
  run "err_cert"
    (Provider_transport.make_error ~message:"tls failed" ~problem:"network"
       ~code:"CERT_HAS_EXPIRED" ~retryable:true ());
  run "err_token_sharing"
    (Provider_transport.make_error ~message:"limit" ~problem:"quota"
       ~code:"subscription_sharing_usage_limit_exceeded" ~retryable:true ());
  run "err_go_refusal"
    (Provider_transport.make_error ~message:"forbidden" ~problem:"auth"
       ~status:403
       ~body:
         "{\"metadata\":{\"reason\":\"lapsed\",\"workspace\":\"wrk_1234567890abcdef\"}}"
       ~retryable:false ());
  print "CASE err_google_429";
  print
    (err_s
       (Runner_provider.error_of_transport_for "google-ai-plan"
          (Provider_transport.make_error ~message:"quota" ~problem:"quota"
             ~status:429 ~headers:[ ("retry-after", "2.5") ] ~retryable:true
             ())));
  print "CASE err_google_403";
  print
    (err_s
       (Runner_provider.error_of_transport_for "google-ai-plan"
          (Provider_transport.make_error ~message:"forbidden" ~problem:"quota"
             ~status:403 ~retryable:true ())))

let cases_optimize () =
  print "CASE optimize_two_step";
  let state = ref [] in
  let changes = ref [] in
  let states = ref [] in
  let config =
    mk_config (catalog_anthropic ()) ~catalog_state:state
      ~on_catalog_state:(fun s -> states := s :: !states)
      ~catalog_state_on_change:(fun delta hash_delta text initial ->
        changes := (delta, hash_delta, text, initial) :: !changes)
      ()
  in
  let request =
    mk_request ~system:[ "You are helpful."; "Extra context." ]
      ~history:hist_simple (mk_agent ~model:(mref "anthropic" "m1" ()) ())
  in
  (match Runner_provider.prepare config request with
   | Ok p -> print (prepared_s p)
   | Error e -> print (err_s e));
  (match Runner_provider.prepare config request with
   | Ok p -> print (prepared_s p)
   | Error e -> print (err_s e));
  List.iter
    (fun (k, v) -> print ("STATE " ^ esc k ^ "=" ^ jsont_s v))
    !state;
  List.iter
    (fun s ->
      print "ONSTATE";
      List.iter (fun (k, v) -> print ("STATE " ^ esc k ^ "=" ^ jsont_s v)) s)
    (List.rev !states);
  List.iter
    (fun (delta, hash_delta, text, initial) ->
      print
        ("CHANGE initial=" ^ string_of_bool initial ^ " text=" ^ esc text);
      List.iter
        (fun (k, v) -> print ("D " ^ esc k ^ "=" ^ opt_jsont_s v))
        delta;
      List.iter
        (fun (k, v) -> print ("HD " ^ esc k ^ "=" ^ opt_s v))
        hash_delta)
    (List.rev !changes)

let () =
  cases_schemas ();
  cases_model_tools ();
  cases_resolve ();
  cases_prepare ();
  cases_attachment ();
  cases_stream ();
  cases_errors ();
  cases_optimize ();
  print "DONE"
