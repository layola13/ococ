(* AE11-S14-PRE oracle driver: pure-surface row set for the 21
   modules lib/ gained at the 181 baseline e5af7620 that have no
   crate in cat-sla-overwrite a807495d. Runs the ORIGINAL modules
   (extracted verbatim by run_oracle.py) against minimal stubs
   for their dependencies (stubs/, real Json + Global_paths).
   Deterministic under the fixed env run_oracle.py sets
   (HOME/XDG/OPENCODE_MEM); no clock, no network, no fs writes
   except codex_clean targets/backup_path name computation.
   Row format: <module>.<case>=<escaped value>. *)

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 32 || Char.code c > 126 ->
          Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let line label value = Printf.printf "%s=%s\n" label (esc value)
let b = function true -> "1" | false -> "0"
let opt = function Some s -> s | None -> "-"
let opts l = String.concat "," l
let result_s = function Ok v -> "ok:" ^ v | Error e -> "err:" ^ e

let base id : Message.base =
  { Message.id; metadata = None; time_created = 0L }

let () =
  (* prompt_guard *)
  let tools = [ ("read", "Read a file"); ("edit", "Edit a file") ] in
  let edited system tools =
    Json.Object
      [
        ("system", Json.Array (List.map (fun s -> Json.String s) system));
        ( "tools",
          Json.Array
            (List.map
               (fun (name, description) ->
                 Json.Object
                   [
                     ("name", Json.String name);
                     ("description", Json.String description);
                   ])
               tools) );
      ]
  in
  line "prompt_guard.same"
    (result_s
       (Result.map (fun () -> "unit")
          (Prompt_guard.validate ~system:[ "sys a"; "sys b" ] ~tools
             (edited [ "sys a"; "sys b" ] tools))));
  line "prompt_guard.system_changed"
    (result_s
       (Result.map (fun () -> "unit")
          (Prompt_guard.validate ~system:[ "sys a" ] ~tools
             (edited [ "sys rewritten" ] tools))));
  line "prompt_guard.tool_changed"
    (result_s
       (Result.map (fun () -> "unit")
          (Prompt_guard.validate ~system:[ "sys a" ] ~tools
             (edited [ "sys a" ] [ ("read", "Read everything") ]))));
  line "prompt_guard.missing_fields"
    (result_s
       (Result.map (fun () -> "unit")
          (Prompt_guard.validate ~system:[] ~tools:[] (Json.Object []))));
  line "prompt_guard.error_message" Prompt_guard.error_message;

  (* startup_target *)
  let resolution_s (r : Startup_target.resolution) =
    let target =
      match r.target with
      | Startup_target.Existing_session id -> "existing:" ^ id
      | Startup_target.New_session_id id -> "new:" ^ id
      | Startup_target.Continued_session id -> "continued:" ^ id
      | Startup_target.Home -> "home"
    in
    let mode =
      match r.prompt_mode with
      | Startup_target.Auto_submit -> "auto"
      | Startup_target.Unsent -> "unsent"
      | Startup_target.No_prompt -> "none"
    in
    target ^ "/" ^ mode
  in
  let resolve = Startup_target.resolve in
  line "startup_target.session_existing"
    (resolution_s
       (resolve ~session_id:(Some "ses_1") ~session_exists:true
          ~continue_:true ~continued_id:(Some "ses_2") ~prompt:(Some "hi")));
  line "startup_target.session_missing"
    (resolution_s
       (resolve ~session_id:(Some "ses_1") ~session_exists:false
          ~continue_:false ~continued_id:None ~prompt:None));
  line "startup_target.home_prompt"
    (resolution_s
       (resolve ~session_id:None ~session_exists:false ~continue_:false
          ~continued_id:None ~prompt:(Some "hi")));
  line "startup_target.continued"
    (resolution_s
       (resolve ~session_id:None ~session_exists:false ~continue_:true
          ~continued_id:(Some "ses_9") ~prompt:(Some "")));
  line "startup_target.continue_home_unsent"
    (resolution_s
       (resolve ~session_id:None ~session_exists:false ~continue_:true
          ~continued_id:None ~prompt:(Some "hi")));
  line "startup_target.should_continue"
    (b (Startup_target.should_continue ~continue_:true ~session_id:None)
    ^ b (Startup_target.should_continue ~continue_:true
           ~session_id:(Some "ses_1"))
    ^ b (Startup_target.initially_resolving ~continue_:false
           ~session_id:None));

  (* codex_clean *)
  line "codex_clean.targets"
    (opts (Codex_clean.targets ~config:"/cfg" ~cwd:"/work"));
  line "codex_clean.backup_path"
    (Codex_clean.backup_path "/cfg/codex-skin.json" "20261221-120000");
  line "codex_clean.run_empty"
    (opts (Codex_clean.run ~config:"/nonexistent-s14pre" ~cwd:"/nonexistent-s14pre" ()));

  (* hashcons_obj *)
  let shared = Hashcons_obj.share [ ("a", [ 1; 2 ]); ("a", [ 1; 2 ]) ] in
  line "hashcons_obj.share_eq"
    (b (shared = [ ("a", [ 1; 2 ]); ("a", [ 1; 2 ]) ]));
  line "hashcons_obj.share_physical"
    (match shared with [ x; y ] -> b (x == y) | _ -> "?");
  let sharer = Hashcons_obj.sharer () in
  let s1 = Hashcons_obj.share_with sharer (String.concat "" [ "ab"; "cd" ]) in
  let s2 = Hashcons_obj.share_with sharer (String.concat "" [ "abc"; "d" ]) in
  line "hashcons_obj.sharer_string" (s1 ^ "/" ^ b (s1 == s2));
  line "hashcons_obj.share_int" (string_of_int (Hashcons_obj.share 42));

  (* shutdown_deadline *)
  line "shutdown_deadline.constants"
    (Printf.sprintf "%d/%d" Shutdown_deadline.deadline_ms
       Shutdown_deadline.log_flush_ms);
  line "shutdown_deadline.format"
    (opts
       (List.map Shutdown_deadline.format_duration [ 0; 999; 1000; 1500; 10000 ]));
  line "shutdown_deadline.report_empty"
    (Shutdown_deadline.report "deadline" []);
  line "shutdown_deadline.report_pending"
    (Shutdown_deadline.report "again" [ ("layer-a", 1500); ("layer-b", 250) ]);
  line "shutdown_deadline.signal_name"
    (opts
       [
         Shutdown_deadline.signal_name Sys.sigterm;
         Shutdown_deadline.signal_name Sys.sigint;
         Shutdown_deadline.signal_name Sys.sighup;
         Shutdown_deadline.signal_name 99;
       ]);

  (* context_usage *)
  let model : Message.model_ref =
    { Message.id = "m1"; providerID = "prov"; variant = None }
  in
  let tokens input output reasoning cache_read cache_write : Message.tokens =
    { Message.input; output; reasoning; cache_read; cache_write }
  in
  let assistant id toks : Message.t =
    Message.Assistant
      {
        base = base id;
        agent = "build";
        model;
        credentialID = None;
        content = [];
        snapshot = None;
        finish = None;
        rawFinish = None;
        native = None;
        cost = None;
        tokens = toks;
        error = None;
        retry = None;
        time_first_token = None;
        time_streamed = None;
        time_completed = None;
      }
  in
  let usage_s = function
    | None -> "-"
    | Some (u : Context_usage.t) ->
        Printf.sprintf "%d/%s/%s/%s/%s" u.tokens
          (Context_usage.model_key u.model)
          (opt u.cached_percent) (b u.cold_start) (b u.has_cache_support)
  in
  line "context_usage.none" (usage_s (Context_usage.of_messages []));
  line "context_usage.basic"
    (usage_s
       (Context_usage.of_messages
          [ assistant "m1" (Some (tokens 100. 50. 10. 0. 0.)) ]));
  line "context_usage.cache"
    (usage_s
       (Context_usage.of_messages
          [ assistant "m1" (Some (tokens 100. 50. 0. 300. 100.)) ]));
  line "context_usage.cold_start"
    (usage_s
       (Context_usage.of_messages
          ~cache_support:[ ("prov/m1", true) ]
          [ assistant "m1" (Some (tokens 100. 50. 0. 0. 0.)) ]));
  line "context_usage.boundary_missing"
    (usage_s
       (Context_usage.of_messages ~boundary:"nope"
          [ assistant "m1" (Some (tokens 100. 50. 0. 0. 0.)) ]));
  line "context_usage.cost_tiers"
    (b
       (Context_usage.cost_tiers_price_cache
          [
            {
              Models_catalog.tier_size = None;
              input = 1.;
              output = 2.;
              cache_read = 0.;
              cache_write = 0.5;
            };
          ])
    ^ b (Context_usage.cost_tiers_price_cache []));

  (* tui_find *)
  let messages : Message.t list =
    [
      Message.User
        {
          base = base "u1";
          text = "Hello hello HELLO";
          files = None;
          agents = None;
          skills = None;
        };
      Message.Assistant
        {
          base = base "a1";
          agent = "build";
          model;
          credentialID = None;
          content =
            [
              Message.Text { text = " say hello "; native = None };
              Message.Reasoning
                {
                  text = "hello reasoning";
                  native = None;
                  time_created = None;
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
        };
    ]
  in
  line "tui_find.parts"
    (opts
       (List.map
          (fun (p : Tui_find.part) ->
            p.message_id ^ ":" ^ p.part_id ^ ":" ^ b p.markdown ^ ":" ^ p.text)
          (Tui_find.parts_of_messages messages)));
  line "tui_find.pattern" (opt (Tui_find.pattern "  HeLLo "));
  line "tui_find.pattern_empty" (opt (Tui_find.pattern "   "));
  line "tui_find.ranges"
    (opts
       (List.map
          (fun (i, j) -> Printf.sprintf "%d-%d" i j)
          (Tui_find.ranges "aaaa" (Some "aa"))));
  line "tui_find.matches"
    (opts
       (List.map
          (fun (m : Tui_find.match_) ->
            Printf.sprintf "%s:%s:%d" m.message_id m.part_id m.occurrence)
          (Tui_find.matches messages "hello")));
  line "tui_find.counts"
    (opts
       (List.map
          (fun (id, n) -> id ^ "=" ^ string_of_int n)
          (Tui_find.counts (Tui_find.matches messages "hello"))));
  line "tui_find.same_match"
    (b
       (Tui_find.same_match
          (Some { Tui_find.message_id = "u1"; part_id = "message"; occurrence = 0 })
          (Some { Tui_find.message_id = "u1"; part_id = "message"; occurrence = 0 }))
    ^ b (Tui_find.same_match None None));

  (* memdiag *)
  line "memdiag.words_mb"
    (Printf.sprintf "%.4f/%.4f" (Memdiag.words_mb 0) (Memdiag.words_mb 131072));
  line "memdiag.on_dumper" (b (Memdiag.on_dumper ()));

  (* session_claim *)
  line "session_claim.sanitize"
    (Session_claim.sanitize "ses_abc-123/../x y");
  line "session_claim.owned_by_self"
    (b (Session_claim.owned_by_self "ses_never_claimed_s14pre"));

  (* frontend_plugin *)
  let fields =
    [
      ("name", Json.String "plug");
      ("keys", Json.Array [ Json.String "a"; Json.Number "1"; Json.String "b" ]);
      ("width", Json.Number "80");
      ("bad", Json.Number "x");
    ]
  in
  line "frontend_plugin.fields"
    (opt (Frontend_plugin.string_field fields "name")
    ^ "/" ^ opts (Frontend_plugin.strings_field fields "keys")
    ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "width")
    ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "bad")
    ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "missing"));
  line "frontend_plugin.spawn_missing"
    (match Frontend_plugin.spawn "/nonexistent-s14pre/frontend" with
     | None -> "-"
     | Some _ -> "some");

  (* port_owner *)
  line "port_owner.listeners"
    (opts
       (List.map
          (fun (pid, addr) -> pid ^ "@" ^ addr)
          (Port_owner.listeners "p123\nn*:4096\np456\nn127.0.0.1:4096\n")));
  line "port_owner.windows_listeners"
    (opts
       (List.map
          (fun (pid, port, addr) -> pid ^ "@" ^ addr ^ ":" ^ port)
          (Port_owner.windows_listeners
             "  TCP    0.0.0.0:4096    0.0.0.0:0    LISTENING    1234\n\
             \  TCP    [::1]:4097    [::]:0    LISTENING    5678\n\
             \  TCP    127.0.0.1:4098    127.0.0.1:5555    ESTABLISHED    9\n")));
  line "port_owner.reserved_range"
    (opt (Port_owner.reserved_range "19405 19504 *\n20000 20010\n" 19450)
    ^ "/" ^ opt (Port_owner.reserved_range "19405 19504\n" 80));
  line "port_owner.matches"
    (b (Port_owner.matches "*" (Some "example.com"))
    ^ b (Port_owner.matches "127.0.0.1" (Some "localhost"))
    ^ b (Port_owner.matches "10.0.0.1" (Some "localhost"))
    ^ b (Port_owner.matches "10.0.0.1" None));
  line "port_owner.remedy_linux" (Port_owner.remedy (Some "PID 1234 (opencode serve)"));
  line "port_owner.remedy_windows"
    (Port_owner.remedy ~platform:"win32" (Some "PID 1234 opencode.exe"));
  line "port_owner.managed_message"
    (Port_owner.managed_message ~port:4096 ~hostname:"127.0.0.1"
       ~owner:"PID 1234 (opencode)" ());
  line "port_owner.managed_message_range"
    (Port_owner.managed_message ~port:19450 ~hostname:"127.0.0.1"
       ~range:"19405-19504" ());

  (* gc_policy: env OPENCODE_MEM=64 fixed by run_oracle.py *)
  line "gc_policy.parse_mb"
    (opts
       (List.map
          (fun s -> opt (Option.map string_of_int (Gc_policy.parse_mb s)))
          [ "64"; "128M"; " 32m "; "0"; "-5"; "abc"; "" ]));
  line "gc_policy.budget_tier"
    (opt (Option.map string_of_int (Gc_policy.budget_mb ()))
    ^ "/" ^ Gc_policy.tier_name ()
    ^ "/" ^ b (Gc_policy.low_mem ()) ^ b (Gc_policy.tight ())
    ^ b (Gc_policy.minimal_ui ()));
  line "gc_policy.by_tier"
    (string_of_int
       (Gc_policy.by_tier ~full:1 ~t128:2 ~t64:3 ~t32:4 ~t16:5 ()));
  line "gc_policy.derived"
    (Printf.sprintf "%.1f/%.1f/%d/%d" (Gc_policy.idle_after ())
       (Gc_policy.compact_every ()) (Gc_policy.growth_div ())
       (Gc_policy.slack_mb ()));

  (* tui_program_status *)
  let pending session_id title state : Tui_program_status.pending =
    {
      Tui_program_status.session_id;
      pending_title = title;
      pending_state = state;
    }
  in
  line "tui_program_status.clip"
    (opt (Tui_program_status.clip (Some "  a\t b\nc  ") 192)
    ^ "/" ^ opt (Tui_program_status.clip (Some "abcdefghij") 8)
    ^ "/" ^ opt (Tui_program_status.clip None 8));
  line "tui_program_status.record_id"
    (Tui_program_status.record_id "ses_abc-1.2"
    ^ "/" ^ Tui_program_status.record_id "bad id/with slash");
  line "tui_program_status.encode_blocked"
    (Tui_program_status.encode
       (Tui_program_status.record_of ~id:"ses_1"
          (pending "ses_1" (Some "Title: x=y")
             (Tui_program_status.Blocked
                (Tui_program_status.Permission, Some "Permission needs input")))));
  line "tui_program_status.root_idle"
    (Tui_program_status.encode (Tui_program_status.root_record []));
  line "tui_program_status.root_multi_blocked"
    (Tui_program_status.encode
       (Tui_program_status.root_record
          [
            pending "ses_1" None
              (Tui_program_status.Blocked (Tui_program_status.Question, None));
            pending "ses_2" None
              (Tui_program_status.Blocked (Tui_program_status.Permission, None));
          ]));
  line "tui_program_status.reports"
    (opts
       (List.map
          (fun (key, record) ->
            key ^ "=" ^ Tui_program_status.encode record)
          (Tui_program_status.reports
             [ pending "ses_1" (Some "T") Tui_program_status.Working ])));
  line "tui_program_status.local_sessions"
    (opts
       (Tui_program_status.local_sessions ~tabs_enabled:true
          ~tab_ids:[ "a"; "b"; "c" ] ~viewed:(Some "c") ~previous:[ "a" ]));
  line "tui_program_status.mini_pending"
    (opts
       (List.map
          (fun (p : Tui_program_status.pending) ->
            p.session_id ^ ":"
            ^
            match p.pending_state with
            | Tui_program_status.Blocked (kind, _) ->
                "blocked:" ^ Tui_program_status.kind_to_string kind
            | Tui_program_status.Working -> "working"
            | Tui_program_status.Done -> "done"
            | Tui_program_status.Error -> "error")
          (Tui_program_status.mini_pending ~session_id:"ses_1" ~title:None
             ~view:`Prompt ~running:false ~queued:2 ~subagent_running:false)));

  (* claude_agent_proc *)
  let getenv_of pairs name = List.assoc_opt name pairs in
  line "claude_agent_proc.home_of"
    (Claude_agent_proc.home_of (getenv_of [ ("HOME", "/home/x") ])
    ^ "/" ^ Claude_agent_proc.home_of (getenv_of []));
  line "claude_agent_proc.config_dirs"
    (opts
       (Claude_agent_proc.config_dirs
          (getenv_of [ ("HOME", "/home/x") ])
          (Some
             (Json.Array
                [ Json.String "~/.claude-work"; Json.String "/abs/dir" ]))));
  line "claude_agent_proc.connection_env"
    (opts
       (List.map
          (fun (k, v) -> k ^ "=" ^ v)
          (Claude_agent_proc.connection_env
             (getenv_of [ ("HOME", "/home/x") ])
             ~settings:
               (Some
                  (Json.Object
                     [
                       ("baseURL", Json.String "https://example.invalid");
                       ("apiKey", Json.String "fake-key");
                       ("configDir", Json.String "~/.claude");
                     ]))
             ~headers:(Some [ ("X-Test", "1") ])
             ~body:(Some (Json.Object [ ("a", Json.Number "1") ])))));
  line "claude_agent_proc.argv"
    (opts
       (Claude_agent_proc.argv ~model:(Some "opus") ~effort:(Some "high")
          ~include_partial:true ~session_id:(Some "ses_1") ~resume:None
          ~persist:false));
  line "claude_agent_proc.argv_resume"
    (opts
       (Claude_agent_proc.argv ~model:None ~effort:None
          ~include_partial:false ~session_id:(Some "ses_1")
          ~resume:(Some "ses_0") ~persist:true));
  line "claude_agent_proc.initialize"
    (Json.to_string
       (Claude_agent_proc.initialize_request
          ~system:(Claude_agent_proc.Preset_append "extra")
          ~tools:
            [
              {
                Claude_agent_proc.name = "read";
                description = "Read";
                input_schema = Json.Object [];
              };
            ]
          ()));

  (* job_recovery *)
  let recovery : Job_recovery.recovery =
    {
      Job_recovery.session_id = "ses_1";
      path = "/tmp/cat.mp4";
      video_id = "vid_1";
      target =
        Some
          {
            Job_recovery.base_directory = "/work";
            cwd = Some "/work/sub";
            agent = Some "build";
            message_id = "msg_1";
            call_id = "call_1";
            authorized_external = [ "/ext" ];
          };
    }
  in
  line "job_recovery.status"
    (opts
       (List.map Job_recovery.status_to_string
          [
            Job_recovery.Running;
            Job_recovery.Completed;
            Job_recovery.Error_status;
            Job_recovery.Cancelled;
          ])
    ^ "/"
    ^ opt
        (Option.map Job_recovery.status_to_string
           (Job_recovery.status_of_string "bogus")));
  line "job_recovery.recovery_json"
    (Json.to_string (Job_recovery.recovery_to_json recovery));
  line "job_recovery.recovery_roundtrip"
    (match
       Job_recovery.recovery_of_string
         (Json.to_string (Job_recovery.recovery_to_json recovery))
     with
     | Some r ->
         r.session_id ^ "/" ^ r.path ^ "/" ^ r.video_id ^ "/"
         ^ (match r.target with
            | Some t -> t.base_directory ^ "," ^ opt t.cwd
            | None -> "-")
     | None -> "-");
  line "job_recovery.outputs"
    (Job_recovery.finished_output [ "/tmp/a.mp4" ]
    ^ "|" ^ Job_recovery.finished_output [ "/tmp/a.mp4"; "/tmp/b.mp4" ]
    ^ "|" ^ Job_recovery.failed_output ~path:"/tmp/a.mp4" "boom"
    ^ "|" ^ Job_recovery.cancelled_output ~path:"/tmp/a.mp4");
  let record : Job_recovery.record =
    {
      Job_recovery.notification_id = "notif_1";
      id = "vid_1";
      session_id = "ses_1";
      title = Some "cat";
      status = Job_recovery.Running;
      output = None;
      error = None;
      recovery;
      time_created = 1000L;
      time_updated = 2000L;
    }
  in
  line "job_recovery.body_state"
    (Job_recovery.body_of_record record
    ^ "|" ^ Job_recovery.state_of_record record
    ^ "|"
    ^ Job_recovery.body_of_record
        { record with status = Job_recovery.Completed; output = None });
  line "job_recovery.notice"
    (Job_recovery.notice_text ~id:"vid_1" ~state:"completed" "done");
  line "job_recovery.upsert_sql" (Job_recovery.upsert_sql record);
  line "job_recovery.pending_memory"
    (string_of_int (List.length (Job_recovery.pending None)));

  (* html_entities *)
  line "html_entities.lookup"
    (opts
       (List.map
          (fun name -> name ^ "=" ^ opt (Html_entities.lookup name))
          [ "amp"; "lt"; "gt"; "quot"; "apos"; "nbsp"; "copy"; "hellip";
            "zwj"; "nosuchentity" ]));
  line "html_entities.table_size"
    (string_of_int (Array.length Html_entities.table));

  (* proxy_flag: fake node values only *)
  line "proxy_flag.validate"
    (opts
       (List.map
          (fun v -> result_s (Proxy_flag.validate_explicit v))
          [
            "http://127.0.0.1:8080";
            "socks5h://proxy.example:1080";
            "127.0.0.1:8080";
            "ftp://example.com";
            "not a url";
            "";
          ]));
  let extract_s args =
    match Proxy_flag.extract args with
    | Ok (rest, mode) ->
        opts rest ^ "|"
        ^ (match mode with
           | None -> "-"
           | Some Proxy_flag.Auto -> "auto"
           | Some (Proxy_flag.Explicit v) -> "explicit:" ^ v)
    | Error e -> "err:" ^ e
  in
  line "proxy_flag.extract_url"
    (extract_s [ "run"; "--proxy"; "http://127.0.0.1:8080"; "hi" ]);
  line "proxy_flag.extract_bare" (extract_s [ "--proxy"; "run"; "hi" ]);
  line "proxy_flag.extract_eq"
    (extract_s [ "--proxy=socks5://127.0.0.1:1080"; "--"; "--proxy" ]);
  line "proxy_flag.extract_empty" (extract_s [ "--proxy=" ]);
  line "proxy_flag.outbound_vless"
    (result_s
       (Result.map Json.to_string
          (Proxy_flag.outbound_of_node
             "vless://00000000-0000-0000-0000-000000000000@example.com:443?security=tls&sni=example.com#node")));
  line "proxy_flag.outbound_trojan"
    (result_s
       (Result.map Json.to_string
          (Proxy_flag.outbound_of_node
             "trojan://fake-password@example.com:443?sni=example.com#node")));
  line "proxy_flag.outbound_json"
    (result_s
       (Result.map Json.to_string
          (Proxy_flag.outbound_of_node
             "{\"type\":\"direct\",\"tag\":\"old\"}")));
  line "proxy_flag.outbound_bad"
    (result_s (Result.map Json.to_string (Proxy_flag.outbound_of_node "hello")));
  line "proxy_flag.config"
    (Json.to_string
       (Proxy_flag.config_of_outbound ~port:1080
          (Json.Object [ ("type", Json.String "direct") ])));
  line "proxy_flag.percent_decode"
    (Proxy_flag.percent_decode "a%20b%zz%2F");

  (* browser_connection *)
  line "browser_connection.constants"
    (Printf.sprintf "%d/%d/%d/%d" Browser_connection.protocol_version
       Browser_connection.request_timeout_ms Browser_connection.max_tunnels
       Browser_connection.tunnel_chunk_bytes);
  let err_s (e : Browser_connection.error) = e.code ^ ":" ^ e.message in
  line "browser_connection.errors"
    (err_s Browser_connection.not_attached_error
    ^ "|" ^ err_s (Browser_connection.dispatch_failed_error "click")
    ^ "|" ^ err_s (Browser_connection.timed_out_error "click" 5000));
  line "browser_connection.base64"
    (Browser_connection.base64_encode "hello?"
    ^ "/"
    ^ opt (Browser_connection.base64_decode "aGVsbG8/")
    ^ "/" ^ opt (Browser_connection.base64_decode "!!!"));
  line "browser_connection.json_string_field"
    (opt
       (Browser_connection.json_string_field "name"
          (Json.Object [ ("name", Json.String "tab") ])));

  (* browser_rpc *)
  line "browser_rpc.constants"
    (Printf.sprintf "%d/%d/%d/%d" Browser_rpc.max_file_bytes
       Browser_rpc.tunnel_chunk_bytes Browser_rpc.max_text
       Browser_rpc.max_wait_ms);
  line "browser_rpc.url"
    ((match Browser_rpc.url_protocol "https://example.com/x" with
      | Some (protocol, rest) -> protocol ^ rest
      | None -> "-")
    ^ "/" ^ b (Browser_rpc.extension_origin "chrome-extension://abc/page.html")
    ^ "/" ^ b (Browser_rpc.extension_origin "https://example.com/")
    ^ "/" ^ Browser_rpc.extension_page_refusal "chrome-extension://abc/");
  line "browser_rpc.loopback"
    (b (Browser_rpc.loopback_address "127.0.0.1")
    ^ b (Browser_rpc.loopback_address "[::1]:4096")
    ^ b (Browser_rpc.loopback_address "192.168.1.1")
    ^ b (Browser_rpc.loopback_address "localhost"));
  line "browser_rpc.matches_url"
    (b (Browser_rpc.matches_url "https://example.com/a" "https://example.com/*")
    ^ b (Browser_rpc.matches_url "https://other.com/a" "https://example.com/*"));
  line "browser_rpc.ids"
    (b (Browser_rpc.tab_id_valid "tab_123e4567-e89b-12d3-a456-426614174000")
    ^ b (Browser_rpc.tab_id_valid "tab_nope")
    ^ b (Browser_rpc.ref_valid "@e12")
    ^ b (Browser_rpc.ref_valid "@e0")
    ^ b (Browser_rpc.file_id_valid "file_123e4567-e89b-12d3-a456-426614174000"));
  line "browser_rpc.base64"
    (Browser_rpc.base64_encode "hello?"
    ^ "/" ^ result_s (Browser_rpc.base64_decode "aGVsbG8/"));
  line "browser_rpc.schema"
    (Json.to_string
       (Browser_tools.json_of_message
          (Browser_rpc.fields_obj
             [
               Browser_rpc.req "name" (Browser_rpc.str ~max_length:10 ());
               Browser_rpc.opt "count" Browser_rpc.count_schema;
             ])));
  line "browser_rpc.validate"
    (let schema =
       Browser_rpc.fields_obj
         [ Browser_rpc.req "name" (Browser_rpc.str ~max_length:3 ()) ]
     in
     let check value =
       match Browser_rpc.validate_against schema value with
       | Ok () -> "ok"
       | Error e -> "err:" ^ e
     in
     check (Json.Object [ ("name", Json.String "ab") ])
     ^ "|"
     ^ check (Json.Object [ ("name", Json.String "abcd") ])
     ^ "|" ^ check (Json.Object []));

  (* browser_tools *)
  line "browser_tools.strings"
    (b (Browser_tools.starts_with_ci "HTTP" "http://x")
    ^ b (Browser_tools.contains_word "cat" "the cat sat")
    ^ b (Browser_tools.contains_word "cat" "concatenate")
    ^ "/" ^ Browser_tools.js_number 1.5
    ^ "/" ^ Browser_tools.json_stringify "a\"b");
  line "browser_tools.paths"
    (Browser_tools.strip_trailing_slash "/a/b/"
    ^ "|" ^ Browser_tools.resolve_path "/work" "sub/file.txt"
    ^ "|" ^ Browser_tools.resolve_path "/work" "/abs/file.txt"
    ^ "|" ^ b (Browser_tools.contains_path "/work" "/work/sub")
    ^ b (Browser_tools.contains_path "/work" "/workshop")
    ^ "|" ^ Browser_tools.relative_path "/work" "/work/sub/file.txt"
    ^ "|" ^ Browser_tools.basename "/a/b/c.txt"
    ^ "|" ^ Browser_tools.dirname "/a/b/c.txt"
    ^ "|" ^ Browser_tools.extname "/a/b/c.txt");
  line "browser_tools.fields"
    (let json =
       Json.Object [ ("a", Json.String "1"); ("n", Json.Number "2.5") ]
     in
     opt (Browser_tools.string_field "a" json)
     ^ "/"
     ^ opt (Option.map (Printf.sprintf "%.1f") (Browser_tools.number_field "n" json))
     ^ "/"
     ^ Json.to_string
         (Browser_tools.remove_field "a"
            (Browser_tools.set_field "b" (Json.Bool true) json)));
  line "browser_tools.message_json_roundtrip"
    (Json.to_string
       (Browser_tools.json_of_message
          (Browser_tools.message_of_json
             (Json.Object
                [
                  ("s", Json.String "x");
                  ("i", Json.Number "3");
                  ("f", Json.Number "2.5");
                  ("b", Json.Bool false);
                  ("n", Json.Null);
                ]))));
  line "browser_tools.authorize_files"
    (result_s
       (Result.map (fun () -> "unit")
          (Browser_tools.authorize_files ~directory:"/work" "read"
             [ "/work/a.txt"; "/outside/b.txt" ])));
  line "browser_tools.percent_decode"
    (opt (Browser_tools.percent_decode "a%20b%2Fc"));

  (* claude_agent *)
  line "claude_agent.record_key"
    (Claude_agent.record_key "ses_1" None
    ^ "|" ^ Claude_agent.record_key "ses_1" (Some "/home/x/.claude"));
  let record : Claude_agent.record =
    {
      Claude_agent.claude_session_id = "cs_1";
      history =
        [ { Claude_agent.hash = "h1"; claude_message_id = Some "cm_1" } ];
      interrupted = false;
    }
  in
  line "claude_agent.record_json"
    (Json.to_string (Claude_agent.record_to_json record));
  line "claude_agent.record_roundtrip"
    (match Claude_agent.record_of_json (Claude_agent.record_to_json record) with
     | Some r ->
         r.claude_session_id ^ "/" ^ string_of_int (List.length r.history)
         ^ "/" ^ b r.interrupted
     | None -> "-");
  line "claude_agent.canonical_hash"
    (Claude_agent.hash_json
       (Json.Object [ ("b", Json.Number "2"); ("a", Json.Number "1") ]));
  let prompt : Claude_agent.prompt_message list =
    [
      { Claude_agent.role = "user"; parts = [ Claude_agent.Text "hello" ] };
      { Claude_agent.role = "assistant"; parts = [ Claude_agent.Text "hi" ] };
    ]
  in
  line "claude_agent.groups"
    (opts
       (List.map
          (fun (g : Claude_agent.group) ->
            Printf.sprintf "%s:%d-%d:%s" g.role g.start g.end_
              (String.sub g.hash 0 8))
          (Claude_agent.groups prompt)));
  line "claude_agent.decide_fresh"
    (match Claude_agent.decide prompt None with
     | Claude_agent.Fresh, start -> "fresh:" ^ string_of_int start
     | Claude_agent.Changed, start -> "changed:" ^ string_of_int start
     | Claude_agent.Catch_up, start -> "catch_up:" ^ string_of_int start
     | Claude_agent.Continue, start -> "continue:" ^ string_of_int start);
  line "claude_agent.model_name"
    (Claude_agent.model_name "Opus 5.5" ^ "|" ^ Claude_agent.model_name "Other");
  line "claude_agent.version"
    (b (Claude_agent.version_at_least "2.1.257" "2.1.200")
    ^ b (Claude_agent.version_at_least "2.0.0" "2.1.200")
    ^ "/" ^ opt (Claude_agent.version_error (Some "2.1.257")));
  line "claude_agent.replace_all"
    (Claude_agent.replace_all "a-b-a" "a" "x");

  Printf.printf "ae11 s14-pre oracle PASS\n"
