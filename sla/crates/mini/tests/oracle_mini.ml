(* Oracle driver for the mini differential: drives the real
   lib/mini.ml (oracle_src copy) over canonical cases mirrored
   case-for-case by mini_harness.sla. argv.(1) is the fixture
   directory (paste file cases); canonical output replaces that
   path with /cwd. Color-on cases run first (NO_COLOR absent);
   the color-off group at the end sets NO_COLOR via putenv. *)

let fixture_dir = Sys.argv.(1)

let esc s =
  let buf = Buffer.create (String.length s + 2) in
  Buffer.add_char buf '"';
  String.iter
    (fun c ->
      let b = Char.code c in
      if c = '"' then Buffer.add_string buf "\\\""
      else if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if b < 32 || b >= 127 then
        Buffer.add_string buf (Printf.sprintf "\\x%02x" b)
      else Buffer.add_char buf c)
    s;
  Buffer.add_char buf '"';
  Buffer.contents buf

let opt = function None -> "-" | Some s -> esc s
let b2s b = if b then "1" else "0"
let ob = function None -> "-" | Some b -> b2s b
let oi = function None -> "-" | Some n -> string_of_int n

let canon s =
  let n = String.length s and m = String.length fixture_dir in
  let buf = Buffer.create n in
  let rec go i =
    if i >= n then ()
    else if i + m <= n && String.sub s i m = fixture_dir then begin
      Buffer.add_string buf "/cwd";
      go (i + m)
    end
    else begin
      Buffer.add_char buf s.[i];
      go (i + 1)
    end
  in
  go 0;
  Buffer.contents buf

let line s = print_endline (canon s)

let kind_name = function
  | Mini.User -> "user"
  | Mini.Assistant -> "assistant"
  | Mini.Reasoning -> "reasoning"
  | Mini.Tool -> "tool"
  | Mini.System -> "system"
  | Mini.Error_entry -> "error"
  | Mini.Summary -> "summary"

let entries_s entries =
  "["
  ^ String.concat ";"
      (List.map (fun (e : Mini.entry) -> kind_name e.kind ^ ":" ^ esc e.text) entries)
  ^ "]"

let json_s j =
  let rec go = function
    | Message.Null -> "null"
    | Message.Bool b -> b2s b
    | Message.Int n -> string_of_int n
    | Message.Float f -> Printf.sprintf "f%016Lx" (Int64.bits_of_float f)
    | Message.String s -> esc s
    | Message.Array items -> "[" ^ String.concat "," (List.map go items) ^ "]"
    | Message.Object fields ->
        "{"
        ^ String.concat ","
            (List.map (fun (k, v) -> esc k ^ ":" ^ go v) fields)
        ^ "}"
  in
  go j

let files_s = function
  | None -> "-"
  | Some files -> "[" ^ String.concat "," (List.map json_s files) ^ "]"

let msg_id_s id = if String.length id <= 4 then id else "@auto"

let msg_s (m : Message.t) =
  let base =
    match m with
    | Message.User u -> "user:" ^ esc u.text ^ ":files=" ^ files_s u.files
    | Message.Assistant a ->
        "assistant:"
        ^ String.concat ","
            (List.map
               (function
                 | Message.Text t -> "text:" ^ esc t.text
                 | Message.Reasoning t -> "reason:" ^ esc t.text
                 | Message.Compaction_part _ -> "cpart"
                 | Message.Tool t -> "tool:" ^ esc t.name)
               a.content)
        ^ ":err="
        ^ (match a.error with None -> "-" | Some e -> esc e.message)
    | Message.Skill s -> "skill:" ^ esc s.name
    | Message.Shell s ->
        "shell:" ^ esc s.command ^ ":" ^ esc s.status ^ ":"
        ^ (match s.exit with None -> "-" | Some f -> string_of_int (int_of_float f))
        ^ ":"
        ^ (match s.output with None -> "-" | Some o -> esc o.output)
    | Message.Compaction c ->
        "compaction:"
        ^ (match c.status with
           | Message.Compaction_running r -> "run:" ^ esc r.summary
           | Message.Compaction_completed r -> "done:" ^ esc r.summary
           | Message.Compaction_failed r -> "fail:" ^ esc r.error.type_ ^ ":" ^ esc r.error.message)
    | _ -> Message.type_name m ^ ":" ^ esc (Message.text_of m)
  in
  msg_id_s (Message.id m) ^ "=" ^ base

let sess_id_s id =
  if id = "ses_test1" then id
  else if String.length id >= 4 && String.sub id 0 4 = "ses_" then "@new:ses"
  else "@new:bad"

let state_s (st : Mini.state) =
  let mode = match st.mode with Mini.Normal -> "N" | Mini.Shell -> "S" in
  let phase = match st.phase with Mini.Idle -> "I" | Mini.Running -> "R" in
  let hist = "[" ^ String.concat "," (List.map esc st.history) ^ "]" in
  let att =
    "["
    ^ String.concat ";"
        (List.map
           (fun (c : Tui_input.file_chip) ->
             esc c.uri ^ "," ^ opt c.name ^ "," ^ opt c.path ^ ","
             ^ esc c.label ^ "," ^ string_of_int c.start ^ ","
             ^ string_of_int c.stop)
           st.attachments)
    ^ "]"
  in
  let msgs = Session.history st.session in
  let last =
    match List.rev msgs with [] -> "-" | m :: _ -> msg_s m
  in
  Printf.sprintf
    "in=%s|cur=%d|mode=%s|ph=%s|first=%s|agent=%s|model=%s|prov=%s|var=%s|status=%s|notice=%s|ia=%s|ea=%s|hist=%s|hi=%s|draft=%s|att=%s|sess=%s,msgs=%d,last=%s|entries=%s"
    (esc st.input) st.cursor mode phase (b2s st.first) (esc st.agent)
    (esc st.model) (esc st.provider) (opt st.variant) (esc st.status)
    (esc st.notice) (b2s st.interrupt_armed) (b2s st.exit_armed) hist
    (oi st.history_index) (esc st.history_draft) att
    (sess_id_s (Session.id st.session))
    (List.length msgs) last (entries_s st.entries)

let action_s = function
  | Mini.Continue -> "continue"
  | Mini.Exit -> "exit"
  | Mini.Submit t -> "submit:" ^ esc t
  | Mini.Shell_submit t -> "shell_submit:" ^ esc t
  | Mini.New_session -> "new_session"
  | Mini.Compact -> "compact"
  | Mini.Settings -> "settings"
  | Mini.Editor -> "editor"
  | Mini.Interrupt -> "interrupt"
  | Mini.Clear_screen -> "clear_screen"
  | Mini.Command_palette -> "command_palette"
  | Mini.Agent_cycle -> "agent_cycle"
  | Mini.Variant_cycle -> "variant_cycle"
  | Mini.Status t -> "status:" ^ esc t

(* --- builders --- *)

let model_ref = { Message.id = "m1"; providerID = "p1"; variant = None }

let mk_session ?title ?agent ?model msgs =
  let s =
    Session.create ~projectID:"proj1"
      ~location:{ Session.directory = "/work"; workspaceID = None }
      ?agent ?model ?title ~time_created:1000L ~time_updated:1000L
      "ses_test1"
  in
  List.iter (fun m -> ignore (Session.add_message s m)) msgs;
  s

let user ?files id text =
  Message.user ~id ~time_created:1001L ?files text

let assistant ?error id content =
  Message.assistant ~id ~time_created:1002L ~agent:"build" ~model:model_ref
    ?error content

let text_part text = Message.Text { text; native = None }

let reasoning_part text =
  Message.Reasoning
    { text; native = None; time_created = None; time_completed = None }

let tool_part name =
  Message.Tool
    {
      id = "t1";
      name;
      executed = None;
      native = None;
      state = Message.Streaming { input = "" };
      time_created = 1002L;
      time_ran = None;
      time_completed = None;
    }

let cpart =
  Message.Compaction_part
    { provider = "p"; id = None; encrypted = None; text = None }

let err type_ message =
  { Message.type_; message; status = None; retryAfterMs = None }

let shell_msg ?exit ?output id command status =
  Message.shell ~id ~time_created:1003L ~shellID:"sh1" ~command ~status
    ?exit ?output ()

let shell_out output =
  { Message.output; cursor = 0; size = String.length output; truncated = false }

let compaction_msg id status =
  Message.Compaction
    { base = Message.base ~id ~time_created:1004L (); reason = "manual"; status }

let skill_msg id name text =
  Message.Skill { base = Message.base ~id ~time_created:1005L (); skill = "sk"; name; text }

let system_msg id text =
  Message.System { base = Message.base ~id ~time_created:1006L (); text; description = None }

let synthetic_msg id text =
  Message.Synthetic { base = Message.base ~id ~time_created:1006L (); text; description = None }

let idle_msg id =
  Message.Idle { base = Message.base ~id ~time_created:1007L (); outcome = "succeeded"; error = None }

let file_obj fields = Message.Object fields

let img_file ?name ?mention uri =
  file_obj
    ([ ("uri", Message.String uri) ]
    @ (match name with Some n -> [ ("name", Message.String n) ] | None -> [])
    @
    match mention with
    | Some t -> [ ("mention", file_obj [ ("text", Message.String t) ]) ]
    | None -> [])

let config_s = function
  | None -> "none"
  | Some (c : Mini.mini_config) ->
      Printf.sprintf "some|replay=%s|limit=%s|mono=%s|footer=%s|splash=%s|shell=%s|turn=%s|think=%s|tools=%s"
        (ob c.cfg_replay) (oi c.cfg_replay_limit) (ob c.cfg_mono)
        (ob c.cfg_footer_show) (ob c.cfg_splash_show)
        (ob c.cfg_shell_output_show) (ob c.cfg_turn_summary_show)
        (ob c.cfg_thinking_show) (ob c.cfg_tools_show)

let options_s (o : Mini.options) =
  Printf.sprintf
    "cont=%s|sid=%s|fork=%s|replay=%s|limit=%s|model=%s|agent=%s|prompt=%s|dir=%s|ver=%s|mono=%s|footer=%s|splash=%s|timing=%s|demo=%s|shellout=%s|turnsum=%s|think=%s|tools=%s"
    (b2s o.continue_) (opt o.session_id) (b2s o.fork) (b2s o.replay)
    (oi o.replay_limit) (opt o.model) (opt o.agent) (opt o.prompt)
    (esc o.directory) (esc o.version) (b2s o.mono) (b2s o.footer_show)
    (b2s o.splash_show) (b2s o.show_timing) (b2s o.demo)
    (b2s o.shell_output_show) (b2s o.turn_summary_show)
    (b2s o.thinking_show) (b2s o.tools_show)

let () =
  Unix.chdir fixture_dir;
  (* fixture files for paste cases *)
  let write_file name content =
    let oc = open_out_bin name in
    output_string oc content;
    close_out oc
  in
  write_file "img.png" "PNGDATA";
  write_file "pic.jpg" "JPG!";
  write_file "doc.pdf" "%PDF-1";
  write_file "icon.svg" "<svg>hi</svg>";
  write_file "my pic.png" "SP";
  write_file "clip.mp4" "VID";
  write_file "note.txt" "hello";
  (try Unix.mkdir "adir.png" 0o755 with _ -> ());
  let big = open_out_bin "big.png" in
  Unix.ftruncate (Unix.descr_of_out_channel big) 20971521;
  close_out big;
  let svg_big = String.make 11000000 'x' in
  write_file "a.svg" svg_big;
  write_file "b.svg" svg_big;

  (* cfg: mini_config_of_text *)
  let cfg_cases =
    [
      "{}";
      "{\"mini\":{}}";
      "{\"mini\":{\"replay\":true,\"replay_limit\":50,\"mono\":true,\"footer\":\"hide\",\"splash\":\"show\",\"shell_output\":\"show\",\"turn_summary\":\"hide\",\"thinking\":\"hide\",\"tools\":\"show\",\"work_spinner\":\"seed\"}}";
      "{\"mini\":{\"replay_limit\":0}}";
      "{\"mini\":{\"replay_limit\":-3}}";
      "{\"mini\":{\"replay_limit\":5.0}}";
      "{\"mini\":{\"replay_limit\":1e3}}";
      "{\"mini\":{\"replay_limit\":\"5\"}}";
      "{\"mini\":{\"replay_limit\":4611686018427387903}}";
      "{\"mini\":{\"replay_limit\":4611686018427387904}}";
      "{\"mini\":{\"replay_limit\":07}}";
      "{\"mini\":{\"work_spinner\":\"bogus\"}}";
      "{\"mini\":{\"work_spinner\":42}}";
      "{\"mini\":{\"work_spinner\":\"block-soft-slide\"}}";
      "{\"mini\":{\"footer\":\"shown\"}}";
      "{\"mini\":{\"footer\":true}}";
      "{\"mini\":{\"footer\":1}}";
      "{\"mini\":{\"replay\":\"true\"}}";
      "{\"mini\":{\"replay\":1}}";
      "{\"mini\":{\"mono\":false,\"unknown\":[1,2]}}";
      "{\"mini\":5}";
      "{\"mini\":\"x\"}";
      "{\"mini\":null}";
      "{\"mini\":[]}";
      "[]";
      "\"x\"";
      "5";
      "null";
      "";
      "not json";
      "{\"mini\":{}} trailing";
      "{\"mini\":{},}";
      "{/*c*/\"mini\":{\"replay\":true}}";
      "{\"mini\":{\"replay\":true,\"replay\":false}}";
      "{\"mini\":{\"footer\":\"sh\x01ow\"}}";
      "{\"mini\":{\"footer\":\"show\"}";
      "{\"other\":{\"x\":1}}";
      "{\"mini\":{\"replay_limit\":5e0}}";
      "{\"mini\":{\"replay_limit\":-0}}";
      "{\"mini\":{\"tools\":\"hide\",\"thinking\":\"show\"}}";
    ]
  in
  List.iteri
    (fun i text ->
      line (Printf.sprintf "cfg%02d|%s" i (config_s (Mini.mini_config_of_text text))))
    cfg_cases;
  let deep = String.make 600 '[' ^ String.make 600 ']' in
  line ("cfgdeep|" ^ config_s (Mini.mini_config_of_text deep));
  let deep_ok = "{\"x\":" ^ String.make 100 '[' ^ "1" ^ String.make 100 ']' ^ "}" in
  line ("cfgdeepok|" ^ config_s (Mini.mini_config_of_text deep_ok));

  (* mrg: merge_mini_config *)
  let c1 =
    {
      Mini.empty_mini_config with
      cfg_replay = Some true;
      cfg_replay_limit = Some 10;
      cfg_mono = Some true;
    }
  in
  let c2 =
    {
      Mini.empty_mini_config with
      cfg_replay = Some false;
      cfg_footer_show = Some false;
    }
  in
  line ("mrg0|" ^ config_s (Some (Mini.merge_mini_config (Some c1) (Some c2))));
  line ("mrg1|" ^ config_s (Some (Mini.merge_mini_config None (Some c2))));
  line ("mrg2|" ^ config_s (Some (Mini.merge_mini_config (Some c1) None)));
  line ("mrg3|" ^ config_s (Some (Mini.merge_mini_config None None)));

  (* app: apply_mini_config *)
  let app_case i options config fr frl =
    line
      (Printf.sprintf "app%d|%s" i
         (options_s (Mini.apply_mini_config options config ~flag_replay:fr ~flag_replay_limit:frl)))
  in
  app_case 0 Mini.default_options c1 None None;
  app_case 1 Mini.default_options c1 (Some false) None;
  app_case 2 Mini.default_options c1 None (Some 7);
  app_case 3
    { Mini.default_options with replay = false; mono = true }
    Mini.empty_mini_config None None;
  app_case 4 Mini.default_options c2 (Some true) (Some 3);

  (* val: validate_options *)
  let val_case i options =
    line
      (Printf.sprintf "val%d|%s" i
         (match Mini.validate_options options with
          | Ok () -> "ok"
          | Error e -> "err:" ^ esc e))
  in
  val_case 0 Mini.default_options;
  val_case 1 { Mini.default_options with replay_limit = Some 0 };
  val_case 2 { Mini.default_options with replay_limit = Some (-5) };
  val_case 3 { Mini.default_options with fork = true };
  val_case 4 { Mini.default_options with fork = true; continue_ = true };
  val_case 5 { Mini.default_options with fork = true; session_id = Some "s" };
  val_case 6 { Mini.default_options with model = Some "openai/gpt-x" };
  val_case 7 { Mini.default_options with model = Some "openai/gpt-x#fast" };
  val_case 8 { Mini.default_options with model = Some "nope" };
  val_case 9 { Mini.default_options with model = Some "/x" };
  val_case 10 { Mini.default_options with model = Some "a/" };
  val_case 11 { Mini.default_options with model = Some "a/b#" };

  (* mi: merge_input *)
  let mi_case i piped prompt =
    line (Printf.sprintf "mi%d|%s" i (opt (Mini.merge_input piped prompt)))
  in
  mi_case 0 None None;
  mi_case 1 (Some "") None;
  mi_case 2 (Some "pipe") None;
  mi_case 3 None (Some "prompt");
  mi_case 4 (Some "") (Some "prompt");
  mi_case 5 (Some "pipe") (Some "prompt");
  mi_case 6 (Some "pipe") (Some "");

  (* cmd: predicates *)
  let cmd_inputs =
    [
      "/exit"; " /QUIT "; ":q"; "/q"; "/exit now"; "/new"; "/NEW"; "/compact";
      "/settings"; "/editor"; "/goal"; "/goal run tests"; "/goalx"; "/goal\tx";
      "/goal\nx"; "/Goal"; "hello"; ""; "  "; "/new x";
    ]
  in
  List.iteri
    (fun i input ->
      line
        (Printf.sprintf "cmd%02d|%s|exit=%s|new=%s|compact=%s|settings=%s|editor=%s|goal=%s"
           i (esc input)
           (b2s (Mini.is_exit_command input))
           (b2s (Mini.is_new_command input))
           (b2s (Mini.is_compact_command input))
           (b2s (Mini.is_settings_command input))
           (b2s (Mini.is_editor_command input))
           (b2s (Mini.is_goal_command input))))
    cmd_inputs;

  (* lbl: display_label *)
  List.iteri
    (fun i id ->
      line (Printf.sprintf "lbl%d|%s|%s" i (esc id) (esc (Mini.display_label id))))
    [ "opencode"; "big-pickle"; "openai"; "build"; "plan"; ""; "gpt-x"; "my_agent"; "a"; "ABC"; "x1" ];

  (* img: user_image_entries *)
  let img_case i files =
    line (Printf.sprintf "img%02d|%s" i (entries_s (Mini.user_image_entries files)))
  in
  img_case 0 None;
  img_case 1 (Some []);
  img_case 2 (Some [ img_file "data:image/png;base64,AAA" ]);
  img_case 3 (Some [ img_file "data:image/png" ]);
  img_case 4 (Some [ img_file ~name:"cat.png" "data:image/png;base64,AAA" ]);
  img_case 5 (Some [ img_file ~mention:"@cat" "data:image/jpeg;base64,BBB" ]);
  img_case 6 (Some [ img_file ~name:"n.png" ~mention:"@m" "data:image/png;base64,AAA" ]);
  img_case 7
    (Some
       [
         img_file ~mention:"@m" "data:image/png;base64,AAA";
         img_file ~mention:"@m" "data:image/png;base64,AAA";
         img_file "data:image/png;base64,CCC";
       ]);
  img_case 8
    (Some
       [
         img_file "data:image/png;base64,AAA";
         img_file "data:image/png;base64,AAA";
       ]);
  img_case 9 (Some [ img_file "https://x/y.png" ]);
  img_case 10 (Some [ img_file "data:image/" ]);
  img_case 11 (Some [ Message.String "junk"; img_file "data:image/gif;base64,G" ]);
  img_case 12
    (Some
       [
         file_obj [ ("uri", Message.Int 5) ];
         file_obj [ ("name", Message.String "x") ];
         img_file "data:image/webp;base64,W";
       ]);
  img_case 13
    (Some
       (List.init 11 (fun i ->
            img_file (Printf.sprintf "data:image/png;base64,%d" i))));
  img_case 14
    (Some
       [
         file_obj
           [
             ("uri", Message.String "data:image/png;base64,AAA");
             ("mention", Message.String "notobj");
           ];
       ]);

  (* ent: entries_of_message *)
  let opt_tools = { Mini.default_options with tools_show = true } in
  let opt_nothink = { Mini.default_options with thinking_show = false } in
  let opt_shellout = { Mini.default_options with shell_output_show = true } in
  let ent_case i options msg =
    line (Printf.sprintf "ent%02d|%s" i (entries_s (Mini.entries_of_message options msg)))
  in
  ent_case 0 Mini.default_options (user "m1" "hello");
  ent_case 1 Mini.default_options (user "m1" "   ");
  ent_case 2 Mini.default_options
    (user ~files:[ img_file "data:image/png;base64,AAA" ] "m1" "");
  ent_case 3 Mini.default_options (skill_msg "m1" "grep" "body");
  ent_case 4 opt_tools (skill_msg "m1" "grep" "body");
  ent_case 5 Mini.default_options (shell_msg "m1" "ls" "running");
  ent_case 6 Mini.default_options (shell_msg ~exit:0. "m1" "ls" "exited");
  ent_case 7 Mini.default_options (shell_msg ~exit:3. "m1" "ls" "exited");
  ent_case 8 Mini.default_options (shell_msg "m1" "ls" "exited");
  ent_case 9 Mini.default_options (shell_msg ~exit:2.9 "m1" "ls" "exited");
  ent_case 10 Mini.default_options (shell_msg "m1" "ls" "timeout");
  ent_case 11 opt_shellout
    (shell_msg ~exit:0. ~output:(shell_out "  out\n") "m1" "ls" "exited");
  ent_case 12 Mini.default_options
    (shell_msg ~exit:0. ~output:(shell_out "out") "m1" "ls" "exited");
  ent_case 13 opt_shellout
    (shell_msg ~output:(shell_out "   ") "m1" "ls" "running");
  ent_case 14 Mini.default_options
    (compaction_msg "m1" (Message.Compaction_running { summary = "" }));
  ent_case 15 Mini.default_options
    (compaction_msg "m1" (Message.Compaction_running { summary = "sum" }));
  ent_case 16 Mini.default_options
    (compaction_msg "m1"
       (Message.Compaction_completed
          {
            model = None;
            credentialID = None;
            native_messages = None;
            native_extra = [];
            summary = "done sum";
            cost = None;
            tokens = None;
          }));
  ent_case 17 Mini.default_options
    (compaction_msg "m1"
       (Message.Compaction_failed { error = err "aborted" "no"; cost = None; tokens = None }));
  ent_case 18 Mini.default_options
    (compaction_msg "m1"
       (Message.Compaction_failed { error = err "boom" "bad"; cost = None; tokens = None }));
  ent_case 19 Mini.default_options (assistant "m1" [ text_part "hi" ]);
  ent_case 20 Mini.default_options (assistant "m1" [ text_part "" ]);
  ent_case 21 Mini.default_options
    (assistant "m1" [ text_part "hi"; tool_part "grep" ]);
  ent_case 22 opt_tools (assistant "m1" [ text_part "hi"; tool_part "grep" ]);
  ent_case 23 Mini.default_options (assistant "m1" [ reasoning_part "thinking aloud" ]);
  ent_case 24 Mini.default_options (assistant "m1" [ reasoning_part "Thinking: already" ]);
  ent_case 25 Mini.default_options (assistant "m1" [ reasoning_part "  " ]);
  ent_case 26 opt_nothink (assistant "m1" [ reasoning_part "secret" ]);
  ent_case 27 Mini.default_options
    (assistant ~error:(err "x" "failed!") "m1" [ text_part "hi"; cpart ]);
  ent_case 28 Mini.default_options (system_msg "m1" "sys");
  ent_case 29 Mini.default_options (idle_msg "m1");
  ent_case 30 Mini.default_options (synthetic_msg "m1" "syn");

  (* eom: entry_of_message *)
  let eom_case i msg =
    let e = Mini.entry_of_message msg in
    line (Printf.sprintf "eom%d|%s:%s" i (kind_name e.kind) (esc e.text))
  in
  eom_case 0 (user "m1" "hello");
  eom_case 1 (user "m1" "");
  eom_case 2 (system_msg "m1" "sys text");
  eom_case 3 (assistant "m1" [ reasoning_part "r"; text_part "t" ]);
  eom_case 4 (shell_msg "m1" "ls" "running");

  (* rep: replay_entries *)
  let rep_msgs =
    [
      user "m1" "one";
      system_msg "m2" "sys";
      assistant "m3" [ text_part "two" ];
      shell_msg ~exit:0. "m4" "ls" "exited";
      idle_msg "m5";
      user "m6" "three";
    ]
  in
  let rep_case i options =
    line
      (Printf.sprintf "rep%d|%s" i
         (entries_s (Mini.replay_entries options (mk_session rep_msgs))))
  in
  rep_case 0 Mini.default_options;
  rep_case 1 { Mini.default_options with replay = false };
  rep_case 2 { Mini.default_options with replay_limit = Some 2 };
  rep_case 3 { Mini.default_options with replay_limit = Some 0 };
  rep_case 4 { Mini.default_options with replay_limit = Some 1 };
  let many = List.init 205 (fun i -> user (Printf.sprintf "u%d" i) (Printf.sprintf "p%d" i)) in
  line
    ("rep5|"
    ^ entries_s (Mini.replay_entries Mini.default_options (mk_session many)));

  (* hist: prompt_history_of_session *)
  let hist_case i msgs =
    line
      (Printf.sprintf "hist%d|[%s]" i
         (String.concat ","
            (List.map esc (Mini.prompt_history_of_session (mk_session msgs)))))
  in
  hist_case 0 [];
  hist_case 1 [ user "m1" "a"; user "m2" "b" ];
  hist_case 2 [ user "m1" "a"; user "m2" "a" ];
  hist_case 3
    [
      user ~files:[ img_file "data:image/png;base64,A" ] "m1" "a";
      user ~files:[ img_file "data:image/png;base64,B" ] "m2" "a";
    ];
  hist_case 4 [ user "m1" "a"; user "m2" "b"; user "m3" "a" ];
  hist_case 5 [ user "m1" "  "; user ~files:[ img_file "data:image/png;base64,A" ] "m2" "" ];
  hist_case 6
    [
      user ~files:[ file_obj [ ("name", Message.String "x") ] ] "m1" "";
      user "m2" "keep";
    ];
  hist_case 7 many;

  (* create *)
  let create_case i options session =
    line (Printf.sprintf "create%d|%s" i (state_s (Mini.create ~options session)))
  in
  create_case 0 Mini.default_options (mk_session []);
  create_case 1 Mini.default_options (mk_session rep_msgs);
  create_case 2
    { Mini.default_options with model = Some "openai/gpt-x#fast" }
    (mk_session []);
  create_case 3
    { Mini.default_options with model = Some "nope" }
    (mk_session []);
  create_case 4
    { Mini.default_options with agent = Some "plan" }
    (mk_session []);
  create_case 5
    { Mini.default_options with replay = false }
    (mk_session rep_msgs);

  (* clean *)
  List.iteri
    (fun i s -> line (Printf.sprintf "clean%d|%s" i (esc (Mini.clean_text s))))
    [ "a\r\nb"; "a\rb"; "a\r\r\nb"; "\r\n"; "plain"; "end\r" ];

  (* splash layout *)
  let splash_case i width version detail mono =
    let label, metadata =
      Mini.entry_splash_layout ~width ~version ~detail ~mono
    in
    line (Printf.sprintf "splash%02d|%s|%s" i (esc label) (esc metadata))
  in
  splash_case 0 80 "1.2.3" "/home/u/proj" false;
  splash_case 1 20 "1.2.3" "/home/u/proj" false;
  splash_case 2 10 "" "" false;
  splash_case 3 40 "" "a/b/c" false;
  splash_case 4 40 "2.0" "a/b/c/d/e" true;
  splash_case 5 80 "" "C:\\x\\y" false;
  splash_case 6 30 "1.0" "/a" false;
  splash_case 7 5 "1.0" "/a/b" false;
  splash_case 8 80 "" "a//b/" false;
  splash_case 9 25 "" "proj" true;
  splash_case 10 15 "9.9" "x" false;
  splash_case 11 80 "1.0" "" false;

  (* splash title *)
  List.iteri
    (fun i (text, mono) ->
      line (Printf.sprintf "title%d|%s" i (esc (Mini.splash_title text mono))))
    [
      ("", false);
      ("  a   b\n c ", false);
      (String.make 60 'x', false);
      (String.make 60 'x', true);
      ("你好世界你好世界你好世界你好世界你好世界你好世界你好世界你好世界你好世界你好世界", false);
      ("short", true);
      ("a\tb\rc", false);
    ];

  (* width probes *)
  let width_strs =
    [
      "";
      "abc";
      "你好世界";
      "😀";
      "👨‍👩‍👧";
      "1️⃣";
      "❤️";
      "❤";
      "🇺🇸";
      "🇺";
      "é";
      "\027[31mred\027[0m";
      "\xff\xfe";
      "\x01\x02";
      "각";
      "क्";
      "a\tb";
      "┃┃";
      "…";
      "› hi";
      "𐀀";
      "\xef\xbf\xbd";
      "क्‍ष";
    ]
  in
  List.iteri
    (fun i s ->
      line
        (Printf.sprintf "width%02d|w=%d|t3=%s|t5=%s|p6=%s" i
           (Mini.text_width s) (esc (Mini.truncate 3 s))
           (esc (Mini.truncate 5 s)) (esc (Mini.pad 6 s))))
    width_strs;

  (* rendering state builders *)
  let base_state () = Mini.create (mk_session []) in
  let rich_state () =
    let st =
      Mini.create
        (mk_session
           [
             user "m1" "hello world";
             assistant "m2" [ text_part "answer text" ];
           ])
    in
    { st with input = "draft"; cursor = 5 }
  in

  (* exit splash *)
  let exit_case i width st =
    line
      (Printf.sprintf "exit%d|[%s]" i
         (String.concat ";" (List.map esc (Mini.exit_splash_lines ~width st))))
  in
  exit_case 0 80 (rich_state ());
  exit_case 1 40 (rich_state ());
  exit_case 2 20 (rich_state ());
  exit_case 3 80 { (rich_state ()) with options = { Mini.default_options with mono = true } };
  exit_case 4 80
    (Mini.create ~options:Mini.default_options
       (mk_session ~title:"My Session" [ user "m1" "hi" ]));
  exit_case 5 30 (Mini.create (mk_session []));
  exit_case 6 80 (Mini.create (mk_session [ user "m1" "first prompt here" ]));

  (* entry lines *)
  let elines_case i width mono entry =
    line
      (Printf.sprintf "elines%02d|[%s]" i
         (String.concat ";" (List.map esc (Mini.entry_lines ~width ~mono entry))))
  in
  let ent kind text = { Mini.kind; text } in
  elines_case 0 40 false (ent Mini.User "hello");
  elines_case 1 40 false (ent Mini.User "  ");
  elines_case 2 40 true (ent Mini.User "hello");
  elines_case 3 10 false (ent Mini.Assistant "the quick brown fox jumps over");
  elines_case 4 40 false (ent Mini.Reasoning "Thinking: deep [REDACTED] thought [REDACTED]");
  elines_case 5 40 false (ent Mini.Reasoning "plain reasoning");
  elines_case 6 40 false (ent Mini.System "  trimmed  ");
  elines_case 7 40 false (ent Mini.Error_entry "oops");
  elines_case 8 40 false (ent Mini.Tool "grep");
  elines_case 9 40 false (ent Mini.Summary "sum");
  elines_case 10 40 false (ent Mini.Assistant "line1\n\nline3");
  elines_case 11 40 false (ent Mini.Assistant "");
  elines_case 12 12 false (ent Mini.User "你好世界你好世界");
  elines_case 13 40 false (ent Mini.Assistant "a\r\nb\rc");

  (* scrollback / placeholder / padding *)
  line
    ("scroll|"
    ^ String.concat ";" (List.map esc (Mini.scrollback_lines ~width:40 (rich_state ()))));
  line
    ("scroll2|"
    ^ String.concat ";"
        (List.map esc
           (Mini.scrollback_lines ~width:40
              { (rich_state ()) with options = { Mini.default_options with splash_show = false } })));
  let ph_case i st = line (Printf.sprintf "ph%d|%s" i (esc (Mini.placeholder_text st))) in
  ph_case 0 (base_state ());
  ph_case 1 { (base_state ()) with mode = Mini.Shell };
  ph_case 2 { (base_state ()) with first = false };
  ph_case 3
    { (base_state ()) with options = { Mini.default_options with mono = true } };
  List.iteri
    (fun i h -> line (Printf.sprintf "pad%d|%d" i (Mini.prompt_padding ~height:h)))
    [ 0; 17; 18; 24; 100 ];

  (* prompt lines / cursor *)
  let plines_case i width height st =
    line
      (Printf.sprintf "plines%d|[%s]" i
         (String.concat ";" (List.map esc (Mini.prompt_lines ~width ~height st))))
  in
  plines_case 0 40 24 (base_state ());
  plines_case 1 40 10 (base_state ());
  plines_case 2 40 24 (rich_state ());
  plines_case 3 12 24 { (base_state ()) with input = "hello world this wraps"; cursor = 22 };
  plines_case 4 12 24
    { (base_state ()) with input = String.make 100 'x'; cursor = 100 };
  plines_case 5 40 24 { (base_state ()) with mode = Mini.Shell };
  plines_case 6 40 24
    { (base_state ()) with options = { Mini.default_options with mono = true }; input = "hi"; cursor = 2 };
  let cur_case i width height st =
    let row, col = Mini.prompt_cursor ~width ~height st in
    line (Printf.sprintf "cur%d|%d,%d" i row col)
  in
  cur_case 0 40 24 (base_state ());
  cur_case 1 40 24 (rich_state ());
  cur_case 2 12 24 { (base_state ()) with input = "hello world this wraps"; cursor = 11 };
  cur_case 3 12 24 { (base_state ()) with input = "hello world this wraps"; cursor = 22 };
  cur_case 4 12 24 { (base_state ()) with input = String.make 100 'x'; cursor = 100 };
  cur_case 5 12 24 { (base_state ()) with input = "你好世界你好"; cursor = 3 };
  cur_case 6 12 10 { (base_state ()) with input = "ab\ncd"; cursor = 4 };

  (* status text / statusline *)
  let stext_case i st = line (Printf.sprintf "stext%d|%s" i (esc (Mini.status_text st))) in
  stext_case 0 (base_state ());
  stext_case 1 { (base_state ()) with exit_armed = true };
  stext_case 2 { (base_state ()) with phase = Mini.Running; interrupt_armed = true };
  stext_case 3 { (base_state ()) with notice = "  note  " };
  stext_case 4 { (base_state ()) with phase = Mini.Running };
  stext_case 5 { (base_state ()) with status = " working " };
  stext_case 6 { (base_state ()) with mode = Mini.Shell };
  stext_case 7
    { (base_state ()) with options = { Mini.default_options with footer_show = false }; mode = Mini.Shell };
  stext_case 8
    { (base_state ()) with options = { Mini.default_options with footer_show = false } };
  let sline_case i width st =
    line (Printf.sprintf "sline%d|%s" i (esc (Mini.statusline ~width st)))
  in
  sline_case 0 80 (rich_state ());
  sline_case 1 40 (rich_state ());
  sline_case 2 20 (rich_state ());
  sline_case 3 10 (rich_state ());
  sline_case 4 80 { (base_state ()) with mode = Mini.Shell };
  sline_case 5 80 { (base_state ()) with notice = "heads up" };
  sline_case 6 80
    { (base_state ()) with agent = "plan"; model = "big-pickle"; provider = "opencode"; variant = Some "fast" };
  sline_case 7 80 { (base_state ()) with exit_armed = true };
  sline_case 8 80
    { (base_state ()) with options = { Mini.default_options with mono = true }; model = "gpt-x"; provider = "openai" };
  sline_case 9 80 { (base_state ()) with phase = Mini.Running };

  (* footer + render *)
  line
    ("footer|"
    ^ String.concat ";" (List.map esc (Mini.footer_lines ~width:40 ~height:24 (rich_state ()))));
  let render_case i width height st =
    line
      (Printf.sprintf "render%d|[%s]|joined=%s" i
         (String.concat ";" (List.map esc (Mini.render_lines ~width ~height st)))
         (esc (Mini.render ~width ~height st)))
  in
  render_case 0 40 10 (base_state ());
  render_case 1 40 24 (rich_state ());
  render_case 2 40 5 (rich_state ());
  render_case 3 20 8
    {
      (base_state ()) with
      entries =
        List.init 10 (fun i ->
            { Mini.kind = Mini.Assistant; text = Printf.sprintf "entry %d" i });
    };
  render_case 4 1 1 (base_state ());

  (* replay on resize *)
  let resize_case i st =
    line (Printf.sprintf "resize%d|%s" i (entries_s (Mini.replay_on_resize st).entries))
  in
  resize_case 0
    { (rich_state ()) with options = { Mini.default_options with replay_limit = Some 1 } };
  resize_case 1
    { (rich_state ()) with options = { Mini.default_options with replay = false } };
  resize_case 2 (rich_state ());

  (* step sequences *)
  let step_seq i st keys =
    let rec go st idx = function
      | [] -> ()
      | key :: rest ->
          let next, action = Mini.step st key in
          line (Printf.sprintf "step%d.%d|%s|%s" i idx (action_s action) (state_s next));
          go next (idx + 1) rest
    in
    go st 0 keys
  in
  let chars s =
    List.map (fun c -> Mini.Char (String.make 1 c)) (List.init (String.length s) (String.get s))
  in
  step_seq 0 (base_state ()) (chars "hi" @ [ Mini.Left; Mini.Char "X"; Mini.Ctrl_a; Mini.Ctrl_e ]);
  step_seq 1 (base_state ()) (chars "!ls" @ [ Mini.Backspace; Mini.Backspace; Mini.Backspace ]);
  step_seq 2
    { (base_state ()) with input = "hello brave world"; cursor = 17 }
    [ Mini.Ctrl_w; Mini.Ctrl_w; Mini.Ctrl_u ];
  step_seq 3
    { (base_state ()) with input = "hello world"; cursor = 5 }
    [ Mini.Ctrl_k; Mini.Ctrl_d; Mini.End; Mini.Ctrl_d; Mini.Delete ];
  step_seq 4
    { (base_state ()) with input = "hello brave world"; cursor = 17 }
    [ Mini.Word_left; Mini.Word_left; Mini.Word_right; Mini.Word_right ];
  step_seq 5
    { (base_state ()) with input = "draft"; cursor = 5 }
    [ Mini.Ctrl_c; Mini.Ctrl_c; Mini.Ctrl_c ];
  step_seq 6 (base_state ()) [ Mini.Ctrl_c; Mini.Char "x"; Mini.Ctrl_c; Mini.Ctrl_c ];
  step_seq 7
    { (base_state ()) with phase = Mini.Running }
    [ Mini.Escape; Mini.Escape ];
  step_seq 8
    { (base_state ()) with mode = Mini.Shell; exit_armed = true }
    [ Mini.Escape ];
  step_seq 9 (base_state ()) [ Mini.Enter ];
  step_seq 10 { (base_state ()) with phase = Mini.Running } [ Mini.Enter ];
  step_seq 11 { (base_state ()) with input = "/exit"; cursor = 5 } [ Mini.Enter ];
  step_seq 12 { (base_state ()) with input = " /QUIT "; cursor = 7 } [ Mini.Enter ];
  step_seq 13 { (base_state ()) with input = "/settings"; cursor = 9 } [ Mini.Enter ];
  step_seq 14 { (base_state ()) with input = "/editor"; cursor = 7 } [ Mini.Enter ];
  step_seq 15 (rich_state ()) [ Mini.Char "/"; Mini.Char "n" ];
  step_seq 16
    { (rich_state ()) with input = "/new"; cursor = 4 }
    [ Mini.Enter; Mini.Char "x" ];
  step_seq 17 { (base_state ()) with input = "/compact"; cursor = 8 } [ Mini.Enter ];
  step_seq 18 { (base_state ()) with input = "/goal run tests"; cursor = 15 } [ Mini.Enter ];
  step_seq 19 { (base_state ()) with input = "/goalx"; cursor = 6 } [ Mini.Enter ];
  step_seq 20
    { (base_state ()) with mode = Mini.Shell; input = "ls -la"; cursor = 6 }
    [ Mini.Enter ];
  step_seq 21 { (base_state ()) with input = "hello"; cursor = 5 } [ Mini.Enter ];
  step_seq 22
    { (base_state ()) with input = "hello"; cursor = 5; history = [ "hello" ] }
    [ Mini.Enter ];
  step_seq 23
    { (base_state ()) with input = "draft"; cursor = 5; history = [ "one"; "two" ] }
    [ Mini.Up; Mini.Up; Mini.Up; Mini.Down; Mini.Down; Mini.Down ];
  step_seq 24
    { (base_state ()) with input = "ab"; cursor = 1; history = [ "one" ] }
    [ Mini.Up; Mini.Down ];
  step_seq 25 (base_state ())
    [ Mini.Newline; Mini.Tab; Mini.Ctrl_x; Mini.Other; Mini.Ctrl_l; Mini.Ctrl_p; Mini.Ctrl_t; Mini.Shift_tab; Mini.Eof ];
  step_seq 26
    { (base_state ()) with input = "ab"; cursor = 2 }
    [ Mini.Backspace; Mini.Left; Mini.Backspace; Mini.Delete; Mini.Right; Mini.Home; Mini.End ];
  step_seq 27 (base_state ()) [ Mini.Char "!"; Mini.Char "!"; Mini.Backspace; Mini.Backspace ];
  step_seq 28
    { (base_state ()) with input = "a  b   "; cursor = 7 }
    [ Mini.Ctrl_w ];
  step_seq 29
    { (base_state ()) with input = "héllo"; cursor = 5 }
    [ Mini.Backspace; Mini.Left; Mini.Char "X" ];

  (* direct submit with explicit id (replace-by-id) *)
  let submit_case i st mid =
    let next, action = Mini.submit ?message_id:mid ?admitted_at:(Some 2000L) st in
    line (Printf.sprintf "submit%d|%s|%s" i (action_s action) (state_s next))
  in
  submit_case 0 { (base_state ()) with input = "hi"; cursor = 2 } (Some "mx");
  submit_case 1
    { (rich_state ()) with input = "again"; cursor = 5 }
    (Some "m1");
  submit_case 2 { (base_state ()) with input = "  "; cursor = 2 } None;

  (* attachments + paste *)
  let paste_case i st text =
    let next, action = Mini.step st (Mini.Paste text) in
    line (Printf.sprintf "paste%02d|%s|%s" i (action_s action) (state_s next))
  in
  paste_case 0 (base_state ()) "plain text";
  paste_case 1 { (base_state ()) with mode = Mini.Shell } "img.png";
  paste_case 2 (base_state ()) "img.png";
  paste_case 3 (base_state ()) "icon.svg";
  paste_case 4 (base_state ()) "doc.pdf";
  paste_case 5 (base_state ()) "missing.png";
  paste_case 6 (base_state ()) "https://x/y.png";
  paste_case 7 (base_state ()) "note.txt";
  paste_case 8 (base_state ()) "clip.mp4";
  paste_case 9 (base_state ()) "\"my pic.png\"";
  paste_case 10 (base_state ()) "img.png pic.jpg";
  paste_case 11 (base_state ()) "img.png missing.png";
  paste_case 12 (base_state ()) "big.png";
  paste_case 13 (base_state ()) "adir.png";
  paste_case 14 (base_state ()) "a.svg b.svg";
  paste_case 15 (base_state ()) "img.png\r\n";
  paste_case 16 { (base_state ()) with input = "see "; cursor = 4 } "img.png";
  paste_case 17 (base_state ()) "file:///work/img.png";
  paste_case 18 (base_state ()) "file:///work/%2fimg.png";
  paste_case 19 (base_state ()) "C:\\img.png";
  paste_case 20 (base_state ()) "'img.png'";
  paste_case 21 (base_state ()) "img.png 'unclosed";
  paste_case 22 (base_state ()) "";
  paste_case 23 (base_state ()) "\r\n";

  (* paste twice (label reuse) then submit *)
  let st1, _ = Mini.step (base_state ()) (Mini.Paste "img.png") in
  let st2, _ = Mini.step st1 (Mini.Paste "img.png") in
  line ("paste24|" ^ state_s st2);
  let st3, act3 = Mini.step st2 Mini.Enter in
  line (Printf.sprintf "paste25|%s|%s" (action_s act3) (state_s st3));
  (* edited-away label drops the chip *)
  let st4 =
    let fresh, _ = Mini.step (base_state ()) (Mini.Paste "img.png") in
    { fresh with input = "gone"; cursor = 4 }
  in
  let st5, act5 = Mini.step st4 Mini.Enter in
  line (Printf.sprintf "paste26|%s|%s" (action_s act5) (state_s st5));
  (* clipboard *)
  Prompt_attach.clipboard_stub := Some (Prompt_attach.Image ("image/png", "QUJD"));
  paste_case 27 (base_state ()) "";
  paste_case 28 { (base_state ()) with mode = Mini.Shell } "";
  Prompt_attach.clipboard_stub := Some (Prompt_attach.Text "clip text");
  paste_case 29 (base_state ()) "";
  Prompt_attach.clipboard_stub := None;
  paste_case 30 (base_state ()) "";

  (* attach_file / label numbering direct *)
  let chip label =
    { Tui_input.uri = "data:image/png;base64,X"; name = None; path = None; label; start = 0; stop = 0 }
  in
  let attach_case i st uri name path =
    line
      (Printf.sprintf "attach%d|%s" i
         (state_s (Mini.attach_file st ~uri ~name ~path)))
  in
  attach_case 0 (base_state ()) "data:video/mp4;base64,V" None None;
  attach_case 1 (base_state ()) "https://x/y.png" None None;
  attach_case 2
    { (base_state ()) with attachments = [ chip "[Image 2]" ] }
    "data:image/png;base64,Y" (Some "y.png") None;
  attach_case 3
    { (base_state ()) with attachments = [ chip "[Image 10]"; chip "[PDF 3]" ] }
    "data:application/pdf;base64,Z" None None;
  attach_case 4
    { (base_state ()) with attachments = [ chip "[Image x]"; chip "[Image 4" ] }
    "data:image/png;base64,Y" None None;

  (* sync_attachments direct *)
  let sync_case i input chips =
    let kept = Mini.sync_attachments input chips in
    line
      (Printf.sprintf "sync%d|[%s]" i
         (String.concat ";"
            (List.map
               (fun (c : Tui_input.file_chip) ->
                 esc c.label ^ "," ^ string_of_int c.start ^ "," ^ string_of_int c.stop)
               kept)))
  in
  sync_case 0 "see [Image 1] ok" [ chip "[Image 1]" ];
  sync_case 1 "[Image 1] and [Image 1]"
    [ chip "[Image 1]"; { (chip "[Image 1]") with uri = "data:image/png;base64,Z" } ];
  sync_case 2 "nothing here" [ chip "[Image 1]" ];
  sync_case 3 "héllo [Image 1]" [ chip "[Image 1]" ];
  sync_case 4 "[PDF 1] x [Image 1]" [ chip "[Image 1]"; chip "[PDF 1]" ];

  (* resolve_pasted direct *)
  let att_s = function
    | Prompt_attach.Svg_text r -> "svg:" ^ esc r.content ^ ":" ^ esc r.filename
    | Prompt_attach.File_data r ->
        "file:" ^ esc r.uri ^ ":" ^ esc r.filename ^ ":" ^ esc r.path
  in
  let resolve_case i video text =
    line
      (Printf.sprintf "resolve%d|%s" i
         (match Prompt_attach.resolve_pasted ~video text with
          | None -> "none"
          | Some atts -> "[" ^ String.concat ";" (List.map att_s atts) ^ "]"))
  in
  resolve_case 0 false "img.png";
  resolve_case 1 true "clip.mp4";
  resolve_case 2 false "clip.mp4";
  resolve_case 3 false "  img.png  ";
  resolve_case 4 false "file://localhost/work/img.png";
  resolve_case 5 false "./img.png";
  resolve_case 6 false "img.png doc.pdf icon.svg";

  (* decoder *)
  let key_s = function
    | Mini.Char t -> "char:" ^ esc t
    | Mini.Paste t -> "paste:" ^ esc t
    | Mini.Enter -> "enter"
    | Mini.Newline -> "newline"
    | Mini.Backspace -> "backspace"
    | Mini.Delete -> "delete"
    | Mini.Ctrl_a -> "ctrl_a"
    | Mini.Ctrl_c -> "ctrl_c"
    | Mini.Ctrl_d -> "ctrl_d"
    | Mini.Ctrl_e -> "ctrl_e"
    | Mini.Ctrl_k -> "ctrl_k"
    | Mini.Ctrl_l -> "ctrl_l"
    | Mini.Ctrl_p -> "ctrl_p"
    | Mini.Ctrl_t -> "ctrl_t"
    | Mini.Ctrl_u -> "ctrl_u"
    | Mini.Ctrl_w -> "ctrl_w"
    | Mini.Ctrl_x -> "ctrl_x"
    | Mini.Escape -> "escape"
    | Mini.Up -> "up"
    | Mini.Down -> "down"
    | Mini.Left -> "left"
    | Mini.Right -> "right"
    | Mini.Word_left -> "word_left"
    | Mini.Word_right -> "word_right"
    | Mini.Home -> "home"
    | Mini.End -> "end"
    | Mini.Tab -> "tab"
    | Mini.Shift_tab -> "shift_tab"
    | Mini.Eof -> "eof"
    | Mini.Other -> "other"
  in
  let keys_s keys = "[" ^ String.concat ";" (List.map key_s keys) ^ "]" in
  let dec_case i chunk =
    line (Printf.sprintf "dec%02d|%s" i (keys_s (Mini.decode_keys chunk)))
  in
  dec_case 0 "abc";
  dec_case 1 "\r";
  dec_case 2 "\n";
  dec_case 3 "\x01\x03\x04\x05\x09\x0b\x0c\x10\x14\x15\x17\x18";
  dec_case 4 "\x7f\x08\x00\x1f\x02";
  dec_case 5 "é";
  dec_case 6 "你";
  dec_case 7 "😀";
  dec_case 8 "\xff";
  dec_case 9 "\xe4\xbd";
  dec_case 10 "\xe4\x28";
  dec_case 11 "\027";
  dec_case 12 "\027a";
  dec_case 13 "\027\027";
  dec_case 14 "\027\r";
  dec_case 15 "\027[A\027[B\027[C\027[D\027[H\027[F\027[Z";
  dec_case 16 "\027[1;5C\027[1;2C\027[1;5D";
  dec_case 17 "\027[3~\027[5~\027[2~\027[7~\027[8~";
  dec_case 18 "\027[27;5;99~\027[27;2;13~\027[27;1;13~";
  dec_case 19 "\027[13;2u\027[9;2u\027[27u\027[127u\027[97;5u\027[97u";
  dec_case 20 "\027[200~hi\027[201~";
  dec_case 21 "\027[200~unterminated";
  dec_case 22 "\027[200~a\027[201~b";
  dec_case 23 "\027[1\x01";
  dec_case 24 "\027OA\027OP";
  dec_case 25 "\027O";
  dec_case 26 "\027[";
  dec_case 27 "\027[200";
  dec_case 28 "a\027[200~x\027[201~b";
  dec_case 29 "\027[99999999999999999999~";
  dec_case 30 "\027[;5C";
  dec_case 31 "\027[1;0C";
  dec_case 32 "\xc0\x80";
  dec_case 33 "\xed\xa0\x80";
  (* chunked feeds *)
  let feed_case i chunks =
    let d = Mini.create_decoder () in
    let outs =
      List.map
        (fun chunk -> keys_s (Mini.feed_decoder d chunk))
        chunks
    in
    line
      (Printf.sprintf "feed%d|%s|flush=%s" i (String.concat "|" outs)
         (keys_s (Mini.flush_decoder d)))
  in
  feed_case 0 [ "\027[1"; ";5C" ];
  feed_case 1 [ "\027[200~ab"; "cd\027[20"; "1~x" ];
  feed_case 2 [ "\xe4"; "\xbd\xa0" ];
  feed_case 3 [ "\027[3" ];
  feed_case 4 [ "a"; ""; "b" ];
  feed_case 5 [ "\027" ];
  feed_case 6 [ "\027[200~partial" ];

  (* --- color-off group (NO_COLOR set) --- *)
  Unix.putenv "NO_COLOR" "1";
  exit_case 10 80 (rich_state ());
  elines_case 20 40 false (ent Mini.User "hello");
  elines_case 21 40 false (ent Mini.Error_entry "oops");
  sline_case 20 80 (rich_state ());
  plines_case 20 40 24 (rich_state ());
  line ("nocolor|color_enabled=" ^ b2s (Mini.color_enabled (rich_state ())));
  render_case 10 40 10 (rich_state ())
