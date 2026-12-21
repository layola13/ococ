(* Differential oracle for claude_agent_proc: drives the
   ORIGINAL lib/claude_agent_proc.ml at e5af7620 (extracted
   verbatim by the runner) plus real lib/json.ml and the
   AE11-S14-PRE Provider_plugins stub face, over the same
   cases as the SLA harness. Process cases spawn a real
   fake-claude child (python script from $CAP_FAKE) through
   Claude_agent_proc.spawn; received stdin lines are read
   back from the child's record file. Request ids are
   normalized oc<pid>- -> oc4242-. *)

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

let replace_all s from into =
  let fl = String.length from in
  let buf = Buffer.create (String.length s) in
  let i = ref 0 in
  while !i < String.length s do
    if !i + fl <= String.length s && String.sub s !i fl = from then begin
      Buffer.add_string buf into;
      i := !i + fl
    end
    else begin
      Buffer.add_char buf s.[!i];
      incr i
    end
  done;
  Buffer.contents buf

let normalize s =
  replace_all s
    ("oc" ^ string_of_int (Unix.getpid ()) ^ "-")
    "oc4242-"

let line label value = Printf.printf "%s=%s\n%!" label (esc (normalize value))
let opt = function Some s -> s | None -> "-"
let opts l = String.concat "," l
let b = function true -> "1" | false -> "0"
let pairs_s l = opts (List.map (fun (k, v) -> k ^ "=" ^ v) l)
let getenv_of pairs name = List.assoc_opt name pairs

let cwd =
  (match Sys.getenv_opt "CAP_CWD" with
   | Some dir -> Unix.chdir dir
   | None -> ());
  Sys.getcwd ()

let fix = Option.value (Sys.getenv_opt "CAP_FIX") ~default:"/nonexistent"
let fake = Option.value (Sys.getenv_opt "CAP_FAKE") ~default:"/nonexistent"
let python = Option.value (Sys.getenv_opt "CAP_PYTHON") ~default:"python3"

let ended_s f =
  try "ok:" ^ f () with Claude_agent_proc.Ended msg -> "ended:" ^ msg

let frame_s f = ended_s (fun () -> Json.to_string (f ()))

(* uuid formatting copied verbatim from the module body
   (the entropy source is the only part replaced), so the
   exact byte layout is checked against the original code. *)
let uuid_of_bytes bytes =
  Bytes.set bytes 6
    (Char.chr ((Char.code (Bytes.get bytes 6) land 0x0f) lor 0x40));
  Bytes.set bytes 8
    (Char.chr ((Char.code (Bytes.get bytes 8) land 0x3f) lor 0x80));
  let hex i = Printf.sprintf "%02x" (Char.code (Bytes.get bytes i)) in
  String.concat ""
    [
      hex 0; hex 1; hex 2; hex 3; "-"; hex 4; hex 5; "-"; hex 6; hex 7;
      "-"; hex 8; hex 9; "-"; hex 10; hex 11; hex 12; hex 13; hex 14;
      hex 15;
    ]

let uuid_shape u =
  let hexish c =
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || c = '-'
  in
  Printf.sprintf "len=%d,dash=%s,ver=%c,var=%s,hex=%s"
    (String.length u)
    (b (u.[8] = '-' && u.[13] = '-' && u.[18] = '-' && u.[23] = '-'))
    u.[14]
    (b (List.mem u.[19] [ '8'; '9'; 'a'; 'b' ]))
    (b (String.for_all hexish u))

let spawn_fake ?(connection = []) ?max_output_tokens ?(args = []) mode tag =
  let received = Filename.concat cwd ("received-" ^ tag ^ ".log") in
  let proc =
    Claude_agent_proc.spawn ~getenv:Sys.getenv_opt ~executable:python
      ~directory:cwd ~connection ~max_output_tokens
      ~args:([ fake; mode; received ] @ args)
  in
  (proc, received)

let print_received label received =
  let lines =
    if Sys.file_exists received then begin
      let ic = open_in_bin received in
      let rec read acc =
        match input_line ic with
        | l -> read (l :: acc)
        | exception End_of_file ->
            close_in ic;
            List.rev acc
      in
      read []
    end
    else []
  in
  line (label ^ ".sent_count") (string_of_int (List.length lines));
  List.iteri
    (fun i l -> line (Printf.sprintf "%s.sent%d" label i) l)
    lines

let status_s proc =
  match proc.Claude_agent_proc.exit_status with
  | None -> "none"
  | Some (Unix.WEXITED n) -> "exited:" ^ string_of_int n
  | Some (Unix.WSIGNALED n) ->
      (* OCaml signal encoding: Sys.sigterm = -11, sigkill = -7 *)
      let posix = match n with -11 -> 15 | -7 -> 9 | n -> n in
      "signaled:" ^ string_of_int posix
  | Some (Unix.WSTOPPED n) -> "stopped:" ^ string_of_int n

let wait_ended proc =
  let rec loop n =
    if Claude_agent_proc.ended proc || n <= 0 then ()
    else begin
      Unix.sleepf 0.02;
      loop (n - 1)
    end
  in
  loop 250

let () =
  (* The session layer runs with SIGPIPE ignored so
     Unix.write raises EPIPE (Ended "claude stdin closed:
     Broken pipe") instead of killing the process. *)
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let open Claude_agent_proc in
  (* constants + isolation env *)
  line "cap.constants"
    (provider_id ^ "/" ^ package ^ "/" ^ setup_url);
  line "cap.isolation_env"
    (opts
       (List.map
          (fun (k, v) -> k ^ "=" ^ opt v)
          isolation_env));
  (* PRE 6 rows, verbatim cases *)
  line "claude_agent_proc.home_of"
    (home_of (getenv_of [ ("HOME", "/home/x") ])
    ^ "/" ^ home_of (getenv_of []));
  line "claude_agent_proc.config_dirs"
    (opts
       (config_dirs
          (getenv_of [ ("HOME", "/home/x") ])
          (Some
             (Json.Array
                [ Json.String "~/.claude-work"; Json.String "/abs/dir" ]))));
  line "claude_agent_proc.connection_env"
    (pairs_s
       (connection_env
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
          ~body:(Some (Json.Object [ ("a", Json.Number "1") ]))));
  line "claude_agent_proc.argv"
    (opts
       (argv ~model:(Some "opus") ~effort:(Some "high")
          ~include_partial:true ~session_id:(Some "ses_1") ~resume:None
          ~persist:false));
  line "claude_agent_proc.argv_resume"
    (opts
       (argv ~model:None ~effort:None ~include_partial:false
          ~session_id:(Some "ses_1") ~resume:(Some "ses_0") ~persist:true));
  line "claude_agent_proc.initialize"
    (Json.to_string
       (initialize_request
          ~system:(Preset_append "extra")
          ~tools:
            [
              {
                name = "read";
                description = "Read";
                input_schema = Json.Object [];
              };
            ]
          ()));
  (* home_of variants *)
  line "cap.home_of_variants"
    (opts
       [
         home_of (getenv_of [ ("HOME", "") ]);
         home_of (getenv_of [ ("HOME", "/") ]);
         home_of (getenv_of [ ("HOME", "rel") ]);
         home_of (getenv_of [ ("HOME", "/first"); ("HOME", "/second") ]);
       ]);
  (* config_dirs variants *)
  let cd env value = opts (config_dirs (getenv_of env) value) in
  let home = [ ("HOME", "/home/x") ] in
  line "cap.config_dirs_none" (cd home None);
  line "cap.config_dirs_string" (cd home (Some (Json.String "~/one")));
  line "cap.config_dirs_mixed"
    (cd home
       (Some
          (Json.Array
             [
               Json.String "rel/dir";
               Json.Number "3";
               Json.Null;
               Json.String "";
               Json.String "~";
               Json.String "~/";
               Json.String "./dot";
               Json.String "../up";
               Json.Bool true;
               Json.Object [];
             ])));
  line "cap.config_dirs_home_root"
    (cd [ ("HOME", "/") ] (Some (Json.String "~/x")));
  line "cap.config_dirs_home_rel"
    (cd [ ("HOME", "relhome") ] (Some (Json.String "~/x")));
  line "cap.config_dirs_home_unset"
    (cd [] (Some (Json.String "~/x")));
  line "cap.config_dirs_nonstring" (cd home (Some (Json.Number "5")));
  (* connection_env variants *)
  let ce env settings headers body =
    pairs_s (connection_env (getenv_of env) ~settings ~headers ~body)
  in
  line "cap.connection_none" (ce home None None None);
  line "cap.connection_all"
    (ce home
       (Some
          (Json.Object
             [
               ("baseURL", Json.String "https://b");
               ("apiKey", Json.String "k");
               ("authToken", Json.String "t");
               ("headerTimeout", Json.Number "1500.9");
               ("chunkTimeout", Json.Number "-5.5");
               ("configDir", Json.Array [ Json.String "/first"; Json.String "/second" ]);
             ]))
       (Some [ ("A", "1"); ("B", "2") ])
       (Some (Json.Object [ ("x", Json.Bool true) ])));
  line "cap.connection_timeouts"
    (ce home
       (Some
          (Json.Object
             [
               ("headerTimeout", Json.Number "1e3");
               ("chunkTimeout", Json.String "9000");
             ]))
       None None);
  line "cap.connection_timeout_types"
    (ce home
       (Some
          (Json.Object
             [
               ("headerTimeout", Json.Bool true);
               ("chunkTimeout", Json.Number "abc");
               ("baseURL", Json.Number "7");
               ("apiKey", Json.Null);
             ]))
       (Some [])
       (Some (Json.Object [])));
  line "cap.connection_body_variants"
    (opts
       [
         ce home None None (Some (Json.Array [ Json.Number "1" ]));
         ce home None None (Some (Json.String "s"));
         ce home None None (Some Json.Null);
         ce home (Some (Json.String "notobject")) None None;
       ]);
  (* without_default_folder *)
  let wdf env conn = pairs_s (without_default_folder (getenv_of env) conn) in
  line "cap.without_default"
    (wdf home [ ("CLAUDE_CONFIG_DIR", "/home/x/.claude"); ("A", "1") ]);
  line "cap.without_default_inherited"
    (wdf
       [ ("HOME", "/home/x"); ("CLAUDE_CONFIG_DIR", "/elsewhere") ]
       [ ("CLAUDE_CONFIG_DIR", "/home/x/.claude") ]);
  line "cap.without_default_inherited_empty"
    (wdf
       [ ("HOME", "/home/x"); ("CLAUDE_CONFIG_DIR", "") ]
       [ ("CLAUDE_CONFIG_DIR", "/home/x/.claude") ]);
  line "cap.without_default_other"
    (wdf home [ ("CLAUDE_CONFIG_DIR", "/home/x/.claude-work") ]);
  line "cap.without_default_absent" (wdf home [ ("A", "1") ]);
  line "cap.without_default_dup"
    (wdf home
       [
         ("CLAUDE_CONFIG_DIR", "/home/x/.claude");
         ("CLAUDE_CONFIG_DIR", "/other");
       ]);
  line "cap.without_default_home_root"
    (wdf [] [ ("CLAUDE_CONFIG_DIR", "/.claude") ]);
  (* which_claude against the fixture tree *)
  let wc env = opt (which_claude (getenv_of env)) in
  line "cap.which_override"
    (wc [ ("OPENCODE_CLAUDE_PATH", "/opt/claude"); ("PATH", "/none") ]);
  line "cap.which_path"
    (wc
       [
         ("OPENCODE_CLAUDE_PATH", "");
         ("PATH", fix ^ "/bin1:" ^ fix ^ "/bin2");
       ]);
  line "cap.which_none" (wc []);
  line "cap.which_empty_path" (wc [ ("PATH", "") ]);
  line "cap.which_no_match" (wc [ ("PATH", fix ^ "/bin1:/nonexistent") ]);
  line "cap.which_empty_entry"
    (wc [ ("PATH", ":" ^ fix ^ "/bin1") ]);
  line "cap.which_trailing_colon"
    (wc [ ("PATH", fix ^ "/bin1:") ]);
  (* uuid *)
  line "cap.uuid_shape" (uuid_shape (uuid ()));
  line "cap.uuid_bytes"
    (uuid_of_bytes
       (Bytes.of_string "\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f"));
  line "cap.uuid_bytes_ff"
    (uuid_of_bytes (Bytes.make 16 '\xff'));
  let partial = Bytes.make 16 '\x00' in
  Bytes.blit_string "\xde\xad\xbe\xef" 0 partial 0 4;
  line "cap.uuid_partial" (uuid_of_bytes partial);
  (* argv variants *)
  line "cap.argv_minimal"
    (opts
       (argv ~model:None ~effort:None ~include_partial:false
          ~session_id:None ~resume:None ~persist:true));
  line "cap.argv_effort_only"
    (opts
       (argv ~model:None ~effort:(Some "low") ~include_partial:true
          ~session_id:None ~resume:(Some "r1") ~persist:false));
  line "cap.argv_websearch" (opts argv_websearch);
  (* Provider_plugins.Claude_agent mirror surface *)
  let module PP = Provider_plugins.Claude_agent in
  line "cap.pp_constants"
    (PP.provider_id ^ "/" ^ PP.integration_name ^ "/" ^ PP.setup_url
   ^ "/" ^ PP.tool_prefix);
  let long_name = String.make 60 'a' in
  line "cap.pp_short"
    (opts
       [
         PP.short_tool_name "read";
         PP.short_tool_name "";
         PP.short_tool_name "a b/c.d";
         PP.short_tool_name long_name;
         PP.short_tool_name (String.make 49 'b');
         PP.short_tool_name (String.make 50 'b');
         PP.short_tool_name "caf\xc3\xa9";
       ]);
  line "cap.pp_original"
    (opts
       [
         opt (PP.original_tool_name "mcp__opencode__read" [ "read"; "edit" ]);
         opt (PP.original_tool_name "mcp__opencode__nope" [ "read" ]);
         opt (PP.original_tool_name "read" [ "read" ]);
       ]);
  let aliases_s = function
    | None -> "-"
    | Some pairs -> pairs_s pairs
  in
  line "cap.pp_aliases"
    (opts
       [
         aliases_s (PP.tool_aliases []);
         aliases_s (PP.tool_aliases [ "read"; "edit" ]);
         aliases_s (PP.tool_aliases [ "read"; "read" ]);
         aliases_s (PP.tool_aliases [ "mcp__opencode__read" ]);
         aliases_s (PP.tool_aliases [ "a b"; "a_b" ]);
       ]);
  line "cap.pp_rewrite"
    (opts
       [
         PP.rewrite_bare_tool_name (PP.tool_aliases [ "read" ]) "read";
         PP.rewrite_bare_tool_name (PP.tool_aliases [ "read" ]) "edit";
         PP.rewrite_bare_tool_name None "read";
       ]);
  line "cap.pp_quota"
    (opts
       [
         opt (PP.quota_body ~limited:true
                ~rejected:(Some (Json.Object [ ("window", Json.String "5h") ])));
         opt (PP.quota_body ~limited:false
                ~rejected:(Some (Json.Object [])));
         opt (PP.quota_body ~limited:true ~rejected:None);
       ]);
  (* tool_definitions / initialize_request variants *)
  let tool name description schema = { name; description; input_schema = schema } in
  line "cap.tool_definitions"
    (Json.to_string
       (tool_definitions
          [
            tool "read" "Read"
              (Json.Object [ ("type", Json.String "object") ]);
            tool "a b" "" Json.Null;
            tool long_name "Long" (Json.Array []);
          ]));
  line "cap.initialize_no_hooks"
    (Json.to_string
       (initialize_request ~hooks:false ~system:(Replace [ "sys" ])
          ~tools:[] ()));
  line "cap.initialize_replace"
    (Json.to_string
       (initialize_request ~system:(Replace [ "a"; "b" ])
          ~tools:[ tool "read" "Read" (Json.Object []) ] ()));
  line "cap.initialize_preset_no_tools"
    (Json.to_string
       (initialize_request ~system:(Preset_append "") ~tools:[] ()));
  line "cap.initialize_dup_tools"
    (Json.to_string
       (initialize_request ~system:(Preset_append "x")
          ~tools:
            [
              tool "read" "one" (Json.Object []);
              tool "read" "two" (Json.Object []);
              tool "mcp__opencode__edit" "three" (Json.Object []);
            ]
          ()));
  (* child_env: base is the real environment; the runner
     pins the keys read back here, order checked via the
     envprint child below. Direct rows use spawn env print. *)
  line "cap.control_subtype"
    (Json.to_string
       (control_subtype "interrupt" [ ("x", Json.Number "1") ]));
  (* frame helpers *)
  let frame =
    Json.Object
      [
        ("type", Json.String "control_response");
        ( "response",
          Json.Object
            [
              ("request_id", Json.String "oc1-2");
              ("subtype", Json.String "success");
            ] );
      ]
  in
  line "cap.frame_helpers"
    (opts
       [
         opt (frame_type frame);
         opt (frame_type (Json.Object []));
         opt (frame_type (Json.String "x"));
         opt (string_field "type" frame);
         b (is_control_response_for "oc1-2" frame);
         b (is_control_response_for "oc1-3" frame);
         b (is_control_response_for "oc1-2" (Json.Object []));
       ]);
  (* --- process: record/respond child --- *)
  let proc, received = spawn_fake "record" "record" in
  line "proc.record.send_user"
    (ended_s (fun () ->
         send_user proc ~uuid:"u-1"
           (Json.Array
              [ Json.Object [ ("type", Json.String "text");
                              ("text", Json.String "hi") ] ]);
         "unit"));
  line "proc.record.next_frame"
    (frame_s (fun () -> next_frame proc ~on_reverse:(fun _ -> Defer)
                 ~timeout_ms:(Some 5000)));
  line "proc.record.send_user_priority"
    (ended_s (fun () ->
         send_user proc ~priority:"next" ~uuid:"u-2" (Json.String "steer");
         "unit"));
  line "proc.record.next_frame2"
    (frame_s (fun () -> next_frame proc ~on_reverse:(fun _ -> Defer)
                 ~timeout_ms:(Some 5000)));
  line "proc.record.send_user_text"
    (ended_s (fun () -> send_user_text proc "search this"; "unit"));
  line "proc.record.next_frame3"
    (frame_s (fun () -> next_frame proc ~on_reverse:(fun _ -> Defer)
                 ~timeout_ms:(Some 5000)));
  line "proc.record.set_model"
    (ended_s (fun () ->
         set_model proc ~on_reverse:(fun _ -> Defer) "opus";
         "unit"));
  line "proc.record.set_effort"
    (ended_s (fun () ->
         set_effort proc ~on_reverse:(fun _ -> Defer) (Some "high");
         "unit"));
  line "proc.record.set_effort_none"
    (ended_s (fun () ->
         set_effort proc ~on_reverse:(fun _ -> Defer) None;
         "unit"));
  line "proc.record.context_usage"
    (frame_s (fun () -> context_usage proc ~on_reverse:(fun _ -> Defer) ()));
  line "proc.record.interrupt"
    (ended_s (fun () ->
         interrupt proc ~on_reverse:(fun _ -> Defer);
         "unit"));
  let id_a = request_id proc in
  let id_b = request_id proc in
  line "proc.record.request_ids" (opts [ id_a; id_b ]);
  line "proc.record.ended" (b (ended proc));
  close proc;
  line "proc.record.status" (status_s proc);
  line "proc.record.ended_after_close" (b proc.ended);
  print_received "proc.record" received;
  line "proc.record.send_after_close"
    (ended_s (fun () -> send_user_text proc "late"; "unit"));
  (* --- process: queue + reverse during control --- *)
  let proc, received = spawn_fake "queue" "queue" in
  let reverse_seen = ref [] in
  let on_reverse frame =
    reverse_seen := frame :: !reverse_seen;
    Reply (Json.Object [ ("hook", Json.String "ok") ])
  in
  line "proc.queue.control"
    (frame_s (fun () ->
         control proc ~on_reverse ~timeout_ms:(Some 5000)
           (control_subtype "initialize" [])));
  line "proc.queue.reverse_seen"
    (opts (List.map Json.to_string (List.rev !reverse_seen)));
  line "proc.queue.next_inbox"
    (frame_s (fun () -> next_frame proc ~on_reverse ~timeout_ms:(Some 5000)));
  line "proc.queue.next_ack"
    (frame_s (fun () -> next_frame proc ~on_reverse ~timeout_ms:(Some 5000)));
  close proc;
  print_received "proc.queue" received;
  (* --- process: reverse-first, error reply --- *)
  let proc, received = spawn_fake "reverse-first" "rev-err" in
  line "proc.rev_err.next"
    (frame_s (fun () ->
         next_frame proc
           ~on_reverse:(fun _ -> Error_reply "hook failed")
           ~timeout_ms:(Some 5000)));
  line "proc.rev_err.next2"
    (frame_s (fun () ->
         next_frame proc ~on_reverse:(fun _ -> Defer)
           ~timeout_ms:(Some 5000)));
  close proc;
  print_received "proc.rev_err" received;
  (* --- process: reverse defer --- *)
  let proc, received = spawn_fake "reverse-defer" "rev-defer" in
  line "proc.rev_defer.next"
    (frame_s (fun () ->
         next_frame proc ~on_reverse:(fun _ -> Defer)
           ~timeout_ms:(Some 5000)));
  close proc;
  print_received "proc.rev_defer" received;
  (* --- process: control error shapes --- *)
  let proc, received = spawn_fake "error" "error" in
  line "proc.error.control"
    (frame_s (fun () ->
         control proc ~on_reverse:(fun _ -> Defer)
           ~timeout_ms:(Some 5000) (control_subtype "set_model" [])));
  close proc;
  print_received "proc.error" received;
  let proc, received = spawn_fake "error-no-msg" "error-no-msg" in
  line "proc.error_no_msg.control"
    (frame_s (fun () ->
         control proc ~on_reverse:(fun _ -> Defer)
           ~timeout_ms:(Some 5000) (control_subtype "set_model" [])));
  close proc;
  print_received "proc.error_no_msg" received;
  let proc, received = spawn_fake "success-noresp" "success-noresp" in
  line "proc.success_noresp.control"
    (frame_s (fun () ->
         control proc ~on_reverse:(fun _ -> Defer)
           ~timeout_ms:(Some 5000) (control_subtype "set_model" [])));
  close proc;
  print_received "proc.success_noresp" received;
  let proc, received = spawn_fake "success-nullresp" "success-nullresp" in
  line "proc.success_nullresp.control"
    (frame_s (fun () ->
         control proc ~on_reverse:(fun _ -> Defer)
           ~timeout_ms:(Some 5000) (control_subtype "set_model" [])));
  close proc;
  print_received "proc.success_nullresp" received;
  (* --- process: frames with junk lines --- *)
  let proc, received = spawn_fake "frames" "frames" in
  line "proc.frames.first"
    (frame_s (fun () -> next_frame proc ~on_reverse:(fun _ -> Defer)
                 ~timeout_ms:(Some 5000)));
  line "proc.frames.second_buffered"
    (frame_s (fun () -> next_frame proc ~on_reverse:(fun _ -> Defer)
                 ~timeout_ms:(Some 0)));
  close proc;
  print_received "proc.frames" received;
  (* --- process: split frame --- *)
  let proc, received = spawn_fake "split" "split" in
  line "proc.split.frame"
    (frame_s (fun () -> next_frame proc ~on_reverse:(fun _ -> Defer)
                 ~timeout_ms:(Some 5000)));
  close proc;
  print_received "proc.split" received;
  (* --- process: exit with stderr tail --- *)
  let proc, received = spawn_fake "exit-stderr" "exit-stderr" in
  line "proc.exit_stderr.read"
    (frame_s (fun () -> read_frame proc ~timeout_ms:(Some 5000)));
  line "proc.exit_stderr.ended" (b proc.ended);
  wait_ended proc;
  line "proc.exit_stderr.status" (status_s proc);
  close proc;
  print_received "proc.exit_stderr" received;
  (* --- process: big stderr tail truncation --- *)
  let proc, _received = spawn_fake "exit-big-stderr" "exit-big" in
  let msg =
    try
      ignore (read_frame proc ~timeout_ms:(Some 5000));
      "no-ended"
    with Ended m -> m
  in
  line "proc.big_stderr.msg"
    (Printf.sprintf "len=%d,head=%s,tail=%s" (String.length msg)
       (String.sub msg 0 32)
       (String.sub msg (String.length msg - 8) 8));
  close proc;
  (* --- process: partial frame then EOF --- *)
  let proc, _received = spawn_fake "partial-exit" "partial" in
  line "proc.partial.read"
    (frame_s (fun () -> read_frame proc ~timeout_ms:(Some 5000)));
  close proc;
  (* --- process: broken pipe --- *)
  let proc, _received = spawn_fake "exit-clean" "exit-clean" in
  wait_ended proc;
  Unix.sleepf 0.1;
  line "proc.broken_pipe.status" (status_s proc);
  line "proc.broken_pipe.send"
    (ended_s (fun () -> send_user_text proc "anyone"; "unit"));
  close proc;
  (* --- process: timeouts + close escalation (SIGTERM) --- *)
  let proc, received = spawn_fake "sleep" "sleep" in
  line "proc.sleep.read_timeout"
    (frame_s (fun () -> read_frame proc ~timeout_ms:(Some 50)));
  line "proc.sleep.control_timeout"
    (frame_s (fun () ->
         control proc ~on_reverse:(fun _ -> Defer)
           ~timeout_ms:(Some 50) (control_subtype "interrupt" [])));
  close proc;
  line "proc.sleep.status" (status_s proc);
  print_received "proc.sleep" received;
  (* --- process: SIGTERM ignored, SIGKILL --- *)
  let proc, _received = spawn_fake "ignore-term" "ignore-term" in
  Unix.sleepf 0.2;
  close proc;
  line "proc.ignore_term.status" (status_s proc);
  let signals_file = Filename.concat cwd "signals-ignore-term.log" in
  let signals =
    if Sys.file_exists signals_file then begin
      let ic = open_in_bin signals_file in
      let rec read acc =
        match input_line ic with
        | l -> read (l :: acc)
        | exception End_of_file ->
            close_in ic;
            List.rev acc
      in
      read []
    end
    else []
  in
  (* close() escalates to SIGKILL after the ignored SIGTERM;
     the final waitpid reaps the child without recording
     exit_status (status stays none above), so the kill is
     verified by the pid being gone (ESRCH). *)
  let dead =
    try
      Unix.kill proc.pid 0;
      false
    with Unix.Unix_error (Unix.ESRCH, _, _) -> true
  in
  line "proc.ignore_term.signals"
    (opts (signals @ if dead then [ "9" ] else []));
  (* --- process: spawn env/argv/directory print --- *)
  let proc, received =
    spawn_fake "envprint" "envprint"
      ~connection:
        [
          ("ANTHROPIC_API_KEY", "fake-key");
          ("CLAUDE_CONFIG_DIR", "/cfg");
          ("CLAUDE_CODE_SIMPLE", "from-connection");
        ]
      ~max_output_tokens:64000
      ~args:(argv ~model:(Some "opus") ~effort:None
               ~include_partial:false ~session_id:(Some "ses_9")
               ~resume:None ~persist:true)
  in
  let env_keys =
    [
      "ANTHROPIC_API_KEY"; "CLAUDE_CONFIG_DIR"; "CLAUDE_CODE_SIMPLE";
      "CLAUDE_CODE_ENTRYPOINT"; "MCP_TOOL_TIMEOUT";
      "CLAUDE_CODE_MAX_OUTPUT_TOKENS"; "MAX_MCP_OUTPUT_TOKENS";
      "CAP_MARKER"; "CLAUDE_CODE_DISABLE_CLAUDE_MDS";
      "ENABLE_TOOL_SEARCH";
    ]
  in
  let child =
    child_env Sys.getenv_opt
      [
        ("ANTHROPIC_API_KEY", "fake-key");
        ("CLAUDE_CONFIG_DIR", "/cfg");
        ("CLAUDE_CODE_SIMPLE", "from-connection");
      ]
      (Some 64000)
  in
  line "proc.envprint.child_env_filtered"
    (opts
       (Array.to_list child
       |> List.filter (fun entry ->
              match String.index_opt entry '=' with
              | Some i -> List.mem (String.sub entry 0 i) env_keys
              | None -> false)));
  line "proc.envprint.frame"
    (frame_s (fun () -> next_frame proc ~on_reverse:(fun _ -> Defer)
                 ~timeout_ms:(Some 5000)));
  close proc;
  print_received "proc.envprint" received;
  line "cap.done" "1"
