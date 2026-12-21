(* Oracle driver for the server_gap Stage A differential: drives
   the verbatim Stage A slice (oracle_src/server_gap.ml) over
   canonical cases mirrored case-for-case by
   server_gap_harness.sla. The cwd seam is the literal "/cwd".
   Float inputs are IEEE bit constants on both sides. *)

open Server_gap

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

let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf

let b2s b = if b then "1" else "0"
let os_ = function None -> "-" | Some s -> esc s
let line s = print_endline s
let jshow j = esc (Json.to_string j)

let jshow_cap j =
  let s = Json.to_string j in
  if String.length s <= 200 then esc s
  else
    Printf.sprintf "jlen=%d head=%s tail=%s" (String.length s)
      (esc (String.sub s 0 40))
      (esc (String.sub s (String.length s - 20) 20))

let oj = function None -> "-" | Some j -> jshow j

let resp (r : Http_server.response) =
  let buf = Buffer.create 256 in
  Printf.bprintf buf "status=%d nh=%d" r.status (List.length r.headers);
  List.iteri
    (fun i (k, v) -> Printf.bprintf buf " h%d=%s=%s" i (esc k) (esc v))
    r.headers;
  Printf.bprintf buf " body=%s" (esc r.body);
  Buffer.contents buf

let resp_line label r = line (label ^ " " ^ resp r)

(* --- seam bookkeeping mirrored from the SLA SgRt --- *)

let hook_calls = ref 0
let hook_last_db = ref (-1)
let hook_record = ref false
let rand_pos = ref 0
let skill_id = ref (-1)

let rt_line () =
  Printf.sprintf
    "rt hook_calls=%d hook_db=%d media_calls=%d media_db=%d upos=%d rpos=%d"
    !hook_calls !hook_last_db Server_media.default_state.attach_calls
    Server_media.default_state.last_db !scripted_urandom_pos !rand_pos

let set_stream stream fail =
  scripted_urandom := stream;
  scripted_urandom_pos := 0;
  scripted_urandom_fail := fail

let set_now_bits bits = scripted_now := Int64.float_of_bits bits

let range_bytes start count =
  String.init count (fun i -> Char.chr ((start + i) land 0xff))

let repeat_byte b count = String.make count (Char.chr b)

let bytes_of_list l =
  let buf = Buffer.create (List.length l) in
  List.iter (fun b -> Buffer.add_char buf (Char.chr b)) l;
  Buffer.contents buf

let big_str () =
  let s = ref "abcd" in
  for _ = 1 to 8 do
    s := !s ^ !s
  done;
  !s

let state_a (st : state) =
  let locs =
    String.concat ";"
      (List.map
         (fun (dir, created, active) ->
           Printf.sprintf "%s@%Lu,%Lu" (esc dir) (Int64.bits_of_float created)
             (Int64.bits_of_float active))
         st.opened_locations)
  in
  Printf.sprintf
    "state auth_pw=%s auth_user=%s machines=%s pair_denied=%s dir=%s proj=%s \
     locs=%d[%s] pair_codes=%d machines_t=%d collections=%d counter=%d \
     policies=%d flags=%s"
    (os_ st.auth.password) (esc st.auth.username) (b2s st.machines_enabled)
    (os_ st.pair_denied) (esc st.directory) (esc st.project_id)
    (List.length st.opened_locations) locs (Hashtbl.length st.pair_codes)
    (Hashtbl.length st.machines) (Hashtbl.length st.collections) st.counter
    (List.length st.policies) (jshow st.flags)

let state_b (st : state) =
  let reg_db, reg_mode, reg_conf =
    match st.registry with
    | Some r ->
        ( r.Machine_link.attached_db,
          esc
            (match r.Machine_link.relay_mode with
             | Machine_link.Custom_relays -> "custom"
             | Machine_link.Public_relays -> "public"),
          r.Machine_link.relay_configures )
    | None -> (-1, "-", 0)
  in
  let relays =
    match st.machine_relays with
    | None -> "-"
    | Some l ->
        Printf.sprintf "%d:[%s]" (List.length l)
          (String.concat ";" (List.map esc l))
  in
  Printf.sprintf
    " registry=%s reg_db=%d reg_mode=%s reg_conf=%d handshakes=%d events=%d \
     pty=%s ppt=%s shell=%s tickets=%d,%Lu,%d mig=%s db=%d relays=%s \
     handoff=%s push_settings=%s push_devices=%d bells=%d oauth=%s \
     push_sent=%d watcher=%s lookup=%s hook=%s prompt=%s"
    (b2s (st.registry <> None)) reg_db reg_mode reg_conf st.handshakes
    (List.length st.events) (b2s (st.pty <> None))
    (b2s (st.persistent_pty <> None)) (b2s (st.shell <> None))
    (Hashtbl.length st.tickets.Pty.Ticket.tickets)
    (Int64.bits_of_float st.tickets.Pty.Ticket.ttl_seconds)
    st.tickets.Pty.Ticket.capacity (b2s (st.migration_status <> None))
    (match st.db with Some db -> db.Sqlite_store.token | None -> -1)
    relays (oj st.pty_handoff) (jshow st.push_settings)
    (Hashtbl.length st.push_devices) (Hashtbl.length st.push_session_bells)
    (b2s (st.oauth_executor <> None)) (Hashtbl.length st.push_sent)
    (b2s (st.push_watcher <> None)) (b2s (st.push_session_lookup <> None))
    (b2s (st.push_hook <> None)) (b2s (st.automation_prompt <> None))

let state_c (st : state) =
  let lead =
    match st.automation_leadership with
    | `Unchecked -> 0
    | `Leader -> 1
    | `Follower -> 2
  in
  Printf.sprintf
    " btickets=%d mcp=%d owner=%s lead=%d slots=%d inflight=%d manual=%d \
     sched=%d delivery=%d seen=%d wcheck=%s esrc=%s door=%s watches=%d \
     wgen=%d hb=%s wake=%s sagent=%s dconf=%s guard=%d,%s follows=%d \
     flocks=%d apub=%s creload=%s skill=%d"
    (Hashtbl.length st.browser_tickets) (Hashtbl.length st.mcp_attached)
    (esc st.automation_owner) lead st.automation_slots_used
    (Hashtbl.length st.automation_inflight)
    (Hashtbl.length st.automation_manual)
    (Hashtbl.length st.automation_scheduled)
    (Hashtbl.length st.automation_delivery)
    (Hashtbl.length st.automation_seen)
    (b2s (st.automation_watch_check <> None))
    (b2s (st.automation_event_source <> None)) (b2s st.automation_doorbell_open)
    (Hashtbl.length st.automation_watches) st.automation_watch_generation
    (b2s (st.automation_heartbeat_stop <> None))
    (b2s (st.automation_wake <> None))
    (b2s (st.automation_session_agent <> None))
    (b2s (st.automation_directory_config <> None))
    st.automation_guard.Server9.generation
    (b2s st.automation_guard.Server9.leading)
    (Hashtbl.length st.asset_follows) (Hashtbl.length st.asset_follow_locks)
    (b2s (st.asset_publish <> None)) (b2s (st.config_reload <> None)) !skill_id

let state_lines label (st : state) =
  line (label ^ " " ^ state_a st ^ state_b st ^ state_c st);
  line (label ^ ".rt " ^ rt_line ())

let reset_counters () =
  hook_calls := 0;
  hook_last_db := -1;
  Server_media.default_state.attach_calls <- 0;
  Server_media.default_state.last_db <- -1;
  rand_pos := 0

let install_hook () =
  load_persisted_hook :=
    fun _state db ->
      if !hook_record then begin
        incr hook_calls;
        hook_last_db := db.Sqlite_store.token
      end

(* Fresh-rt mirror: seams at h_rt_fresh values, counters zero,
   default_state fields reset (owner fixed at init = uuid of
   bytes 0..15, as in the SLA rt_new). *)
let fresh () =
  set_stream (range_bytes 0 16) false;
  scripted_urandom_pos := 16;
  set_now_bits 0x41d954fc40200000L;
  scripted_pid := 4242;
  scripted_rand_ints := [];
  hook_record := false;
  reset_counters ();
  install_hook ();
  skill_id := -1;
  home_key_exists := false;
  home_key_contents := "";
  home_key_written := None;
  home_key_create_fail := false;
  Machine_link.derive_ok := true;
  Global_paths.scripted_data := "/gp/data";
  Global_paths.scripted_state := "/gp/state";
  Global_paths.mkdir_record := [];
  let st = default_state in
  st.auth <- { Server_auth.password = None; username = "opencode" };
  st.machines_enabled <- false;
  st.pair_denied <- None;
  st.directory <- "/cwd";
  st.project_id <- "";
  st.opened_locations <- [];
  Hashtbl.clear st.pair_codes;
  Hashtbl.clear st.machines;
  Hashtbl.clear st.collections;
  st.counter <- 0;
  st.policies <- [];
  st.flags <- Json.Object [];
  st.registry <- None;
  st.handshakes <- 0;
  st.events <- [];
  st.pty <- None;
  st.persistent_pty <- None;
  st.shell <- None;
  Hashtbl.clear st.tickets.Pty.Ticket.tickets;
  st.migration_status <- None;
  st.db <- None;
  st.machine_relays <- None;
  st.pty_handoff <- None;
  st.push_settings <- Json.Object [ ("paused", Json.Bool false) ];
  Hashtbl.clear st.push_devices;
  Hashtbl.clear st.push_session_bells;
  st.oauth_executor <- None;
  Hashtbl.clear st.push_sent;
  st.push_watcher <- None;
  st.push_session_lookup <- None;
  st.push_hook <- None;
  st.automation_prompt <- None;
  Hashtbl.clear st.browser_tickets;
  Hashtbl.clear st.mcp_attached;
  st.automation_leadership <- `Unchecked;
  st.automation_slots_used <- 0;
  Hashtbl.clear st.automation_inflight;
  Hashtbl.clear st.automation_manual;
  Hashtbl.clear st.automation_scheduled;
  Hashtbl.clear st.automation_delivery;
  Hashtbl.clear st.automation_seen;
  st.automation_watch_check <- None;
  st.automation_event_source <- None;
  st.automation_doorbell_open <- false;
  Hashtbl.clear st.automation_watches;
  st.automation_watch_generation <- 0;
  st.automation_heartbeat_stop <- None;
  st.automation_wake <- None;
  st.automation_session_agent <- None;
  st.automation_directory_config <- None;
  st.automation_guard.Server9.generation <- 0;
  st.automation_guard.Server9.leading <- false;
  Hashtbl.clear st.asset_follows;
  Hashtbl.clear st.asset_follow_locks;
  st.asset_publish <- None;
  st.config_reload <- None;
  st.skill_provider <- None

let uuid_case label =
  let u = random_uuid () in
  line (Printf.sprintf "%s uuid=%s upos=%d" label (esc u) !scripted_urandom_pos)

let s1 () =
  fresh ();
  set_stream (range_bytes 0 16) false;
  uuid_case "S1.1";
  set_stream (repeat_byte 255 16) false;
  uuid_case "S1.2";
  set_stream (repeat_byte 0 16) false;
  uuid_case "S1.3";
  set_stream
    (bytes_of_list [ 16; 50; 84; 118; 154; 188; 255; 240; 0; 127; 128; 200; 1; 2; 3; 4 ])
    false;
  uuid_case "S1.4";
  set_stream (bytes_of_list [ 1; 2; 3; 4; 5 ]) false;
  uuid_case "S1.5";
  set_stream "" false;
  uuid_case "S1.6";
  set_now_bits 0x41d954fc40200000L;
  scripted_pid := 4242;
  set_stream "" true;
  uuid_case "S1.7";
  set_now_bits 0xbff8000000000000L;
  scripted_pid := 7;
  uuid_case "S1.8";
  set_now_bits 0x0000000000000000L;
  scripted_pid := 0;
  uuid_case "S1.9";
  set_now_bits 0x4132d687e4189375L;
  scripted_pid := 999999;
  uuid_case "S1.10";
  set_now_bits 0x7ff8000000000001L;
  scripted_pid := 42;
  uuid_case "S1.11";
  set_stream (range_bytes 0 32) false;
  uuid_case "S1.12a";
  uuid_case "S1.12b";
  set_now_bits 0x7ff0000000000000L;
  scripted_pid := 3;
  set_stream "" true;
  uuid_case "S1.13";
  set_now_bits 0x43d0000000000000L;
  scripted_pid := 4611686018427387903;
  uuid_case "S1.14"

let rb_case label count =
  let out =
    try hex (random_bytes count)
    with
    | End_of_file -> "raise:End_of_file"
    | Sys_error m -> "raise:Sys_error:" ^ esc m
    | Invalid_argument m -> "raise:Invalid_argument:" ^ esc m
    | Failure m -> "raise:Failure:" ^ esc m
  in
  line (Printf.sprintf "%s out=%s upos=%d" label out !scripted_urandom_pos)

let s2 () =
  fresh ();
  set_stream "abc" false;
  rb_case "S2.1" 0;
  rb_case "S2.2" 3;
  set_stream (range_bytes 0 32) false;
  rb_case "S2.3a" 16;
  rb_case "S2.3b" 16;
  set_stream (range_bytes 0 16) false;
  rb_case "S2.4" 32;
  set_stream (range_bytes 0 16) false;
  rb_case "S2.5" (-1);
  set_stream "" true;
  rb_case "S2.6" 4;
  rb_case "S2.7" (-1);
  set_stream (range_bytes 200 5) false;
  rb_case "S2.8" 5;
  set_stream (range_bytes 0 20) false;
  uuid_case "S2.9a";
  rb_case "S2.9b" 4

let now_case label bits =
  set_now_bits bits;
  line (Printf.sprintf "%s bits=%Lu now_ms=%d" label bits (now_ms ()))

let s3 () =
  fresh ();
  now_case "S3.1" 0x0000000000000000L;
  now_case "S3.2" 0x8000000000000000L;
  now_case "S3.3" 0x3ff8000000000000L;
  now_case "S3.4" 0x3f4d7dbf487fcb92L;
  now_case "S3.5" 0xbf4d7dbf487fcb92L;
  now_case "S3.6" 0xbff8000000000000L;
  now_case "S3.7" 0x41d954fc4007df3bL;
  now_case "S3.8" 0x3fb999999999999aL;
  now_case "S3.9" 0x4132d687e4189375L;
  now_case "S3.10" 0x0000000000000001L;
  now_case "S3.11" 0x43d0000000000000L;
  now_case "S3.12" 0xc3d0000000000000L;
  now_case "S3.13" 0x43e0000000000000L;
  now_case "S3.14" 0x46293e5939a08ceaL;
  now_case "S3.15" 0xc6293e5939a08ceaL;
  now_case "S3.16" 0x7ff0000000000000L;
  now_case "S3.17" 0xfff0000000000000L;
  now_case "S3.18" 0x7ff8000000000001L;
  now_case "S3.19" 0x7fefffffffffffffL;
  now_case "S3.20" 0x4340000000000000L;
  now_case "S3.21" 0x43c0000000000000L;
  now_case "S3.22" 0x4330624dd2f1a9fcL

let s4 () =
  fresh ();
  set_stream (range_bytes 0 64) false;
  let st1 = make_state ~directory:"/cwd" () in
  state_lines "S4.1" st1;
  let st2 =
    make_state ~password:(Some "pw") ~machines_enabled:true
      ~pair_denied:"no" ~directory:"/work" ~project_id:"p1" ()
  in
  state_lines "S4.2" st2;
  let st3 =
    make_state ~password:(Some "") ~pair_denied:"" ~directory:"" ()
  in
  state_lines "S4.3" st3;
  let st4 =
    make_state ~machines_enabled:true
      ~directory:(bytes_of_list [ 47; 100; 195; 169 ])
      ~project_id:(bytes_of_list [ 112; 114; 226; 130; 172 ]) ()
  in
  state_lines "S4.4" st4;
  set_stream "" true;
  set_now_bits 0x41d954fc40200000L;
  scripted_pid := 4242;
  let st5 = make_state ~directory:"/cwd" () in
  state_lines "S4.5" st5

let s5 () =
  fresh ();
  configure ();
  state_lines "S5.1" default_state;
  fresh ();
  default_state.auth <- { Server_auth.password = None; username = "custom" };
  configure ~password:"secret" ();
  state_lines "S5.2" default_state;
  fresh ();
  configure ~machines_enabled:true ();
  state_lines "S5.3" default_state;
  fresh ();
  configure ~pair_denied:"closed" ();
  state_lines "S5.4" default_state;
  fresh ();
  configure ~directory:"/work" ();
  state_lines "S5.5" default_state;
  fresh ();
  configure ~directory:"/work" ();
  set_now_bits 0x3ff8000000000000L;
  configure ~directory:"/work" ();
  configure ~directory:"/other" ();
  state_lines "S5.6" default_state;
  fresh ();
  configure ~project_id:"proj" ();
  state_lines "S5.7" default_state;
  fresh ();
  configure ~db:{ Sqlite_store.token = 7 } ();
  state_lines "S5.8" default_state;
  fresh ();
  hook_record := true;
  configure ~db:{ Sqlite_store.token = 9 } ();
  configure ~db:{ Sqlite_store.token = 11 } ();
  state_lines "S5.9" default_state;
  fresh ();
  default_state.registry <- Some (Machine_link.make_registry_face ());
  configure ~db:{ Sqlite_store.token = 5 } ();
  state_lines "S5.10" default_state;
  fresh ();
  default_state.registry <- Some (Machine_link.make_registry_face ());
  configure ~machine_relays:(Some [ "r1"; "r2" ]) ();
  state_lines "S5.11" default_state;
  fresh ();
  default_state.registry <- Some (Machine_link.make_registry_face ());
  configure ~machine_relays:(Some []) ();
  state_lines "S5.12" default_state;
  fresh ();
  default_state.registry <- Some (Machine_link.make_registry_face ());
  configure ~machine_relays:None ();
  state_lines "S5.13" default_state;
  fresh ();
  configure ~machine_relays:(Some [ "x" ]) ();
  state_lines "S5.14" default_state;
  fresh ();
  configure ~pty_handoff:(Some (Json.Object [ ("a", Json.Number "1") ])) ();
  state_lines "S5.15" default_state;
  fresh ();
  configure ~pty_handoff:(Some (Json.Object [ ("a", Json.Number "1") ])) ();
  configure ~pty_handoff:None ();
  state_lines "S5.16" default_state;
  fresh ();
  default_state.registry <- Some (Machine_link.make_registry_face ());
  hook_record := true;
  configure ~password:"pw2" ~machines_enabled:true
    ~pair_denied:"denied!" ~directory:"/combo" ~project_id:"pc"
    ~db:{ Sqlite_store.token = 42 } ~machine_relays:(Some [ "relay-a" ])
    ~pty_handoff:(Some (Json.String "hand")) ();
  state_lines "S5.17" default_state;
  fresh ();
  set_now_bits 0x7ff8000000000001L;
  configure ~directory:"/nan" ();
  state_lines "S5.18" default_state;
  fresh ();
  set_now_bits 0x8000000000000000L;
  configure ~directory:"/negzero" ();
  state_lines "S5.19" default_state;
  fresh ();
  set_now_bits 0x7ff0000000000000L;
  configure ~directory:"/inf" ();
  state_lines "S5.20" default_state;
  fresh ();
  set_stream (range_bytes 0 64) false;
  scripted_urandom_pos := 16;
  let st21 = make_state ~directory:"/cwd" () in
  attach_db st21 { Sqlite_store.token = 3 };
  state_lines "S5.21" st21;
  fresh ();
  set_stream (range_bytes 0 64) false;
  scripted_urandom_pos := 16;
  hook_record := true;
  let st22 = make_state ~directory:"/cwd" () in
  st22.registry <- Some (Machine_link.make_registry_face ());
  attach_db st22 { Sqlite_store.token = 4 };
  state_lines "S5.22" st22

let s6 () =
  resp_line "S6.1" (json Json.Null);
  resp_line "S6.2" (json ~status:201 (Json.Bool true));
  resp_line "S6.3" (json ~status:404 (Json.Number "1.50"));
  resp_line "S6.4" (json (Json.String "hi"));
  resp_line "S6.5"
    (json (Json.String (bytes_of_list [ 34; 92; 10; 9; 1; 195; 169 ])));
  resp_line "S6.6"
    (json (Json.Array [ Json.Number "1"; Json.String "x"; Json.Null ]));
  resp_line "S6.7"
    (json (Json.Object [ ("a", Json.Number "1"); ("a", Json.Number "2") ]));
  resp_line "S6.8" (json (Json.String (big_str ())));
  resp_line "S6.9" (data (Json.Number "7"));
  resp_line "S6.10" (data ~status:202 (Json.Object []));
  let stw = make_state ~directory:"/work" () in
  resp_line "S6.11" (location_data stw (Json.String "v"));
  let ste = make_state ~directory:"" () in
  resp_line "S6.12" (location_data ste Json.Null);
  let stu = make_state ~directory:(bytes_of_list [ 47; 226; 130; 172 ]) () in
  resp_line "S6.13" (location_data stu (Json.Number "3"));
  resp_line "S6.14" no_content

let req_qh query headers : Http_server.request =
  { method_ = "GET"; path = "/x"; query; headers; body = "" }

let rd_case label st request =
  line
    (Printf.sprintf "%s dir=%s %s" label
       (esc (requested_directory st request))
       (resp (location_data_for st request (Json.Number "1"))))

let s6b () =
  let st = make_state ~directory:"/state" () in
  rd_case "S6.15" st (req_qh [ ("location[directory]", "/query") ] []);
  rd_case "S6.16" st
    (req_qh [ ("location[directory]", "") ]
       [ ("x-opencode-directory", "/header") ]);
  rd_case "S6.17" st (req_qh [] [ ("x-opencode-directory", "%2Fwork%20dir") ]);
  rd_case "S6.18" st (req_qh [] [ ("x-opencode-directory", "%zz%2%41a+b%") ]);
  rd_case "S6.19" st (req_qh [] [ ("x-opencode-directory", "") ]);
  rd_case "S6.20" st (req_qh [] [ ("X-OPENCODE-DIRECTORY", "/upper") ]);
  rd_case "S6.21" st
    (req_qh
       [ ("location[directory]", "/first"); ("location[directory]", "/second") ]
       []);
  rd_case "S6.22" st (req_qh [ ("Location[directory]", "/case") ] []);
  rd_case "S6.23" st (req_qh [ ("location[directory]", "%2Fnotdecoded") ] []);
  rd_case "S6.24" st (req_qh [] [])

let s6c () =
  resp_line "S6.25"
    (error "InvalidRequestError" [ ("field", Json.String "name") ] "bad");
  resp_line "S6.26" (error "ConflictError" [] "clash");
  resp_line "S6.27"
    (error "ServiceUnavailableError" [ ("service", Json.String "db") ] "down");
  resp_line "S6.28" (error "UnknownError" [] "???");
  resp_line "S6.29"
    (error "RpcError"
       [
         ("data", Json.Number "1");
         ("type", Json.String "t1");
         ("type", Json.String "t2");
         ("code", Json.Number "9");
       ]
       "rpcfail");
  resp_line "S6.30"
    (error "RpcInternalError" [ ("data", Json.String "x") ] "inner");
  resp_line "S6.31" (error "ForbiddenError" [ ("id", Json.String "u1") ] "no");
  resp_line "S6.32" (error "NopeError" [] "who");
  resp_line "S6.33"
    (error "InvalidRequestError"
       [ ("message", Json.String "inner"); ("_tag", Json.String "fake") ]
       "outer");
  resp_line "S6.34" (invalid "m1");
  resp_line "S6.35" (invalid ~field:"f" "m2");
  resp_line "S6.36" (invalid ~kind:"k" "m3");
  resp_line "S6.37" (invalid ~field:"f" ~kind:"k" "m4");
  resp_line "S6.38" (forbidden "");
  resp_line "S6.39" (unauthorized "login");
  resp_line "S6.40" (unavailable "svc" "later");
  resp_line "S6.41" (payload_error "Expected object");
  resp_line "S6.42" (forbidden (bytes_of_list [ 34; 10; 195; 169 ]));
  resp_line "S6.43"
    (error "SessionNotFoundError" [ ("sessionID", Json.String "s1") ] "gone")

let ref_case label =
  let out =
    try esc (unknown_error_ref ())
    with
    | Invalid_argument m -> "raise:Invalid_argument:" ^ esc m
    | Failure m -> "raise:Failure:" ^ esc m
  in
  line (Printf.sprintf "%s out=%s rpos=%d" label out !rand_pos)

let set_rand vals =
  scripted_rand_ints := vals;
  rand_pos := 0

(* random_int in the oracle slice pops scripted_rand_ints; count
   pops by wrapping: recompute consumed from remaining length. *)
let ref_case_counted label total =
  let out =
    try esc (unknown_error_ref ())
    with
    | Invalid_argument m -> "raise:Invalid_argument:" ^ esc m
    | Failure m -> "raise:Failure:" ^ esc m
  in
  rand_pos := total - List.length !scripted_rand_ints;
  line (Printf.sprintf "%s out=%s rpos=%d" label out !rand_pos)

let rows_str st directory =
  match st.skill_provider with
  | None -> "-"
  | Some provider ->
      let items = provider directory in
      Printf.sprintf "%d:[%s]" (List.length items)
        (String.concat ";" (List.map jshow items))

let set_skill st id =
  skill_id := id;
  let provider =
    if id = 0 then fun dir -> [ Json.String ("skill:" ^ dir) ]
    else fun _ -> []
  in
  set_skill_provider st provider

let s6d () =
  fresh ();
  set_rand [ 0; 1; 2; 3; 4; 5; 6; 7 ];
  ref_case_counted "S6.44" 8;
  set_rand [ 15; 15; 15; 15; 15; 15; 15; 15; 9 ];
  ref_case_counted "S6.45" 9;
  set_rand [ 1; 2; 3 ];
  ref_case_counted "S6.46" 3;
  set_rand [ 1; 16; 3 ];
  ref_case_counted "S6.47" 3;
  set_rand [ -1 ];
  ref_case_counted "S6.48" 1;
  let st = make_state ~directory:"/cwd" () in
  skill_id := -1;
  line (Printf.sprintf "S6.49 rows=%s skill=%d" (rows_str st "/d") !skill_id);
  set_skill st 0;
  line (Printf.sprintf "S6.50 rows=%s skill=%d" (rows_str st "/d") !skill_id);
  set_skill st 1;
  line (Printf.sprintf "S6.51 rows=%s skill=%d" (rows_str st "/d") !skill_id);
  set_skill st 7;
  line (Printf.sprintf "S6.52 rows=%s skill=%d" (rows_str st "/d") !skill_id)

let pb_case label body =
  let request : Http_server.request =
    { method_ = "POST"; path = "/x"; query = []; headers = []; body }
  in
  let out =
    match parse_body request with
    | Ok v -> "ok " ^ jshow_cap v
    | Error r -> resp r
  in
  line (label ^ " " ^ out)

let s7 () =
  pb_case "S7.1" "";
  pb_case "S7.2" " ";
  pb_case "S7.3" (bytes_of_list [ 9; 13; 32 ]);
  pb_case "S7.4" "\n";
  pb_case "S7.5" " \n ";
  pb_case "S7.6" "{}";
  pb_case "S7.7" "{\"a\":1}";
  pb_case "S7.8" "[]";
  pb_case "S7.9" "123";
  pb_case "S7.10" "\"x\"";
  pb_case "S7.11" "null";
  pb_case "S7.12" "true";
  pb_case "S7.13" "{bad";
  pb_case "S7.14" "{\"a\":}";
  pb_case "S7.15" "{\"a\":1}extra";
  pb_case "S7.16" " {\"a\" : [1, 2.5, \"x\\u00e9\"]} ";
  pb_case "S7.17" "{\"a\":1,\"a\":2}";
  pb_case "S7.18" "{\"n\":1e999,\"m\":-0,\"k\":1.50}";
  pb_case "S7.19" "{\"a\":01}";
  pb_case "S7.20" "{\"a\":1.}";
  pb_case "S7.21" "{\"s\":\"\\\"\\\\\\/\\b\\f\\n\\r\\t\\u0041\"}";
  pb_case "S7.22" "{\"s\":\"\\ud83d\\ude00\"}";
  pb_case "S7.23" "{\"s\":\"\\ud800\"}";
  pb_case "S7.24" (bytes_of_list [ 123; 34; 115; 34; 58; 34; 1; 34; 125 ]);
  pb_case "S7.25" "{\"a\":1,}";
  pb_case "S7.26" "//note\n{}";
  pb_case "S7.27" "{\"a\":/*c*/2}";
  let deep =
    "{\"a\":" ^ String.make 50 '[' ^ "1" ^ String.make 50 ']' ^ "}"
  in
  pb_case "S7.28" deep;
  pb_case "S7.29" "{\"\":\"emptykey\",\"b\":null}";
  pb_case "S7.30" "{\"a\":[true,false,null,{\"b\":\"c\"}]}"

let sf_case label payload name =
  line (Printf.sprintf "%s out=%s" label (os_ (string_field payload name)))

let s7b () =
  let p1 =
    Json.Object
      [
        ("a", Json.String "va");
        ("b", Json.Number "2");
        ("a", Json.String "dup");
        ("", Json.String "empty");
      ]
  in
  sf_case "S7.31" p1 "a";
  sf_case "S7.32" p1 "b";
  sf_case "S7.33" p1 "missing";
  sf_case "S7.34" p1 "";
  sf_case "S7.35" (Json.Array []) "a";
  sf_case "S7.36" (Json.String "a") "a";
  sf_case "S7.37" Json.Null "a";
  let p2 =
    match Json.parse "{\"x\":\"y\",\"x\":\"z\"}" with
    | Ok v -> v
    | Error _ -> Json.Null
  in
  sf_case "S7.38" p2 "x"

let wc_case label input pattern =
  line
    (Printf.sprintf "%s in=%s pat=%s m=%s" label (esc input) (esc pattern)
       (b2s (Permission.wildcard_match input pattern)))

let s8 () =
  wc_case "S8.1" "" "";
  wc_case "S8.2" "" "*";
  wc_case "S8.3" "a" "?";
  wc_case "S8.4" "ab" "?";
  wc_case "S8.5" "abc" "a*c";
  wc_case "S8.6" "abc" "a*d";
  wc_case "S8.7" "foo" "foo *";
  wc_case "S8.8" "foo bar" "foo *";
  wc_case "S8.9" "foo  bar" "foo *";
  wc_case "S8.10" "foobar" "foo *";
  wc_case "S8.11" "a/b" "a\\b";
  wc_case "S8.12" "a\\b" "a/b";
  wc_case "S8.13" "ABC" "abc";
  wc_case "S8.14" (bytes_of_list [ 195; 137 ]) (bytes_of_list [ 195; 169 ]);
  let em = bytes_of_list [ 240; 159; 152; 128 ] in
  wc_case "S8.15" em "?";
  wc_case "S8.16" em "??";
  wc_case "S8.17" em "*";
  wc_case "S8.18" (bytes_of_list [ 255 ]) "?";
  wc_case "S8.19" (bytes_of_list [ 195; 40 ]) "??";
  wc_case "S8.20" (bytes_of_list [ 195; 40 ]) "?";
  wc_case "S8.21" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "*a*a*a*b";
  wc_case "S8.22" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaab" "*a*a*a*b";
  wc_case "S8.23" "" " *";
  wc_case "S8.24" " x" " *";
  wc_case "S8.25" "x" " *";
  wc_case "S8.26" "ab" "a* *";
  wc_case "S8.27" "a b" "a* *";
  wc_case "S8.28" "*" "*";
  wc_case "S8.29" "server/x" "server/*";
  wc_case "S8.30" "server" "server/*"

let policy action resource effect_ =
  Json.Object
    [
      ("action", Json.String action);
      ("resource", Json.String resource);
      ("effect", Json.String effect_);
    ]

let policy_m action resource effect_ message =
  Json.Object
    [
      ("action", Json.String action);
      ("resource", Json.String resource);
      ("effect", Json.String effect_);
      ("message", Json.String message);
    ]

let pol_case label st action resource =
  let found, effect_, message =
    match policy_statement st action resource with
    | Some (e, m) -> (true, e, m)
    | None -> (false, "", "")
  in
  line
    (Printf.sprintf "%s found=%s effect=%s msg=%s eff=%s pair=%s" label
       (b2s found) (esc effect_) (esc message)
       (os_ (policy_effect st action resource))
       (os_ (pair_denied_message st)))

let s8b () =
  let mk policies =
    let st = make_state ~directory:"/cwd" () in
    st.policies <- policies;
    st
  in
  pol_case "S8.31" (mk []) "experimental.server.pair" "*";
  pol_case "S8.32"
    (mk [ policy_m "experimental.server.pair" "*" "deny" "no pair" ])
    "experimental.server.pair" "*";
  pol_case "S8.33"
    (mk [ policy "experimental.server.pair" "*" "deny" ])
    "experimental.server.pair" "*";
  pol_case "S8.34"
    (mk [ policy_m "experimental.server.pair" "*" "allow" "ok" ])
    "experimental.server.pair" "*";
  pol_case "S8.35"
    (mk [ policy_m "other.action" "*" "deny" "no" ])
    "experimental.server.pair" "*";
  let st6 = mk [ policy_m "experimental.server.pair" "server/*" "deny" "scoped" ] in
  pol_case "S8.36" st6 "experimental.server.pair" "*";
  pol_case "S8.37" st6 "experimental.server.pair" "server/x";
  pol_case "S8.38"
    (mk
       [
         Json.Object
           [
             ("action", Json.String "experimental.server.pair");
             ("resource", Json.String "*");
           ];
       ])
    "experimental.server.pair" "*";
  pol_case "S8.39"
    (mk
       [
         Json.Object
           [
             ("action", Json.Number "1");
             ("resource", Json.String "*");
             ("effect", Json.String "deny");
           ];
       ])
    "experimental.server.pair" "*";
  pol_case "S8.40"
    (mk
       [
         policy_m "experimental.server.pair" "*" "deny" "first";
         policy_m "experimental.server.pair" "*" "allow" "second";
       ])
    "experimental.server.pair" "*";
  pol_case "S8.41"
    (mk
       [
         Json.Object
           [
             ("action", Json.String "experimental.server.pair");
             ("resource", Json.String "*");
             ("effect", Json.String "deny");
             ("message", Json.Number "5");
           ];
       ])
    "experimental.server.pair" "*";
  let st12 = mk [ policy_m "experimental.server.pair" "*" "deny" "policy" ] in
  st12.pair_denied <- Some "preset";
  pol_case "S8.42" st12 "experimental.server.pair" "*";
  let st13 = mk [ policy_m "a.b" "res?" "deny" "q" ] in
  pol_case "S8.43" st13 "a.b" "res1";
  pol_case "S8.44" st13 "a.b" "res12"

let s9 () =
  line ("S9.1 trim=" ^ esc (Http_server.trim ""));
  line ("S9.2 trim=" ^ esc (Http_server.trim " "));
  line ("S9.3 trim=" ^ esc (Http_server.trim (bytes_of_list [ 9; 32; 120; 32; 9; 13 ])));
  line ("S9.4 trim=" ^ esc (Http_server.trim "\nx\n"));
  line ("S9.5 trim=" ^ esc (Http_server.trim (bytes_of_list [ 13; 32; 120 ])));
  line ("S9.6 trim=" ^ esc (Http_server.trim (bytes_of_list [ 120; 13; 13 ])));
  line ("S9.7 trim=" ^ esc (Http_server.trim (bytes_of_list [ 11; 120; 11 ])));
  line ("S9.8 pct=" ^ esc (Http_server.percent_decode ""));
  line ("S9.9 pct=" ^ esc (Http_server.percent_decode "%"));
  line ("S9.10 pct=" ^ esc (Http_server.percent_decode "%1"));
  line ("S9.11 pct=" ^ esc (Http_server.percent_decode "%12"));
  line ("S9.12 pct=" ^ esc (Http_server.percent_decode "%1x%x1"));
  line ("S9.13 pct=" ^ esc (Http_server.percent_decode "a+b"));
  line ("S9.14 pct=" ^ esc (Http_server.percent_decode "%2f%2F"));
  line ("S9.15 pct=" ^ esc (Http_server.percent_decode "%00%ff"));
  line ("S9.16 pct=" ^ esc (Http_server.percent_decode "100%"));
  line ("S9.17 pct=" ^ esc (Http_server.percent_decode "%e2%82%ac"));
  let rq = req_qh [] [ ("x-a", "1"); ("x-a", "2"); ("X-B", "3") ] in
  line ("S9.18 hdr=" ^ os_ (Http_server.header rq "X-A"));
  line ("S9.19 hdr=" ^ os_ (Http_server.header rq "x-b"));
  line ("S9.20 hdr=" ^ os_ (Http_server.header rq "missing"));
  let rq2 = req_qh [ ("k", "v1"); ("k", "v2") ] [] in
  line ("S9.21 qry=" ^ os_ (Http_server.query_param rq2 "k"));
  line ("S9.22 qry=" ^ os_ (Http_server.query_param rq2 "K"))

(* --- Stage B sections --- *)

let exn_str f =
  try f ()
  with
  | Failure m -> "Failure " ^ esc m
  | Sys_error m -> "Sys_error " ^ esc m
  | End_of_file -> "End_of_file"
  | Invalid_argument m -> "Invalid_argument " ^ esc m
  | Unix.Unix_error (e, fn, arg) ->
      Printf.sprintf "unix_error %s %s %s"
        (match e with Unix.EEXIST -> "EEXIST" | _ -> "OTHER")
        fn (esc arg)

let evs_line label evs =
  line (Printf.sprintf "%s n=%d" label (List.length evs));
  List.iteri
    (fun i (t, d, id) ->
      line
        (Printf.sprintf "%s ev%d type=%s data=%s id=%s" label i (esc t)
           (jshow d) (os_ id)))
    evs

let s10 () =
  fresh ();
  let st = default_state in
  evs_line "S10.1" (drain_events_with_id st);
  record_event st "a.b" (Json.Object [ ("x", Json.Number "1") ]);
  record_event st "c" (Json.String "hi");
  record_event st "dup" (Json.Object [ ("k", Json.Number "1"); ("k", Json.Number "2") ]);
  line (Printf.sprintf "S10.2 events=%d" (List.length st.events));
  evs_line "S10.3"
    (List.map (fun (t, d) -> (t, d, None)) (drain_events st));
  evs_line "S10.4" (drain_events_with_id st);
  record_event_id st ~id:"evt_1" "shell.started" (Json.Object []);
  record_event st "plain" Json.Null;
  record_event_id st ~id:"" "empty.id" (Json.Bool true);
  evs_line "S10.5" (drain_events_with_id st);
  for i = 0 to 49 do
    record_event st ("n" ^ string_of_int i) (Json.Number (string_of_int (i * 7)))
  done;
  let evs = drain_events_with_id st in
  let checksum =
    List.fold_left
      (fun acc (t, d, _) -> acc + String.length t + String.length (Json.to_string d))
      0 evs
  in
  line
    (Printf.sprintf "S10.6 n=%d sum=%d first=%s last=%s" (List.length evs)
       checksum
       (match evs with (t, _, _) :: _ -> esc t | [] -> "-")
       (match List.rev evs with (t, _, _) :: _ -> esc t | [] -> "-"));
  record_event st "after" (Json.Array [ Json.Number "1"; Json.String "z" ]);
  evs_line "S10.7" (drain_events_with_id st)

let regs_line label (st : state) =
  let pty =
    match st.pty with
    | None -> "-"
    | Some r -> Printf.sprintf "polls=%d dir=%s scripted=%d" r.Pty.polls (esc r.Pty.directory) (List.length !(r.Pty.scripted))
  in
  let ppt =
    match st.persistent_pty with
    | None -> "-"
    | Some r ->
        Printf.sprintf "polls=%d root=%s handoff=%s scripted=%d" r.Pty.Persistent.polls
          (esc r.Pty.Persistent.root) (oj r.Pty.Persistent.handoff)
          (List.length !(r.Pty.Persistent.scripted))
  in
  let shell =
    match st.shell with
    | None -> "-"
    | Some r ->
        Printf.sprintf "polls=%d out=%s dir=%s scripted=%d" r.Shell_registry.polls
          (esc r.Shell_registry.output_dir) (esc r.Shell_registry.directory)
          (List.length !(r.Shell_registry.scripted))
  in
  line (Printf.sprintf "%s pty=[%s] ppt=[%s] shell=[%s] events=%d" label pty ppt shell (List.length st.events))

let s11 () =
  fresh ();
  let st = default_state in
  poll_registries st;
  regs_line "S11.1" st;
  let r1 = pty_registry st in
  regs_line "S11.2" st;
  r1.Pty.scripted := [ ("pty.open", Json.Object [ ("id", Json.String "p1") ]) ];
  let r2 = pty_registry st in
  line (Printf.sprintf "S11.3 same_scripted=%d" (List.length !(r2.Pty.scripted)));
  poll_registries st;
  regs_line "S11.4" st;
  evs_line "S11.5" (drain_events_with_id st);
  r1.Pty.scripted := [ ("pty.data", Json.String "x"); ("pty.exit", Json.Number "0") ];
  poll_registries st;
  poll_registries st;
  regs_line "S11.6" st;
  evs_line "S11.7" (drain_events_with_id st);
  fresh ();
  st.pty_handoff <- Some (Json.Object [ ("v", Json.Number "3") ]);
  ignore (persistent_registry st);
  regs_line "S11.8" st;
  (match st.persistent_pty with
   | Some r -> r.Pty.Persistent.scripted := [ ("ppt.up", Json.Null) ]
   | None -> ());
  poll_registries st;
  evs_line "S11.9" (drain_events_with_id st);
  fresh ();
  Global_paths.scripted_state := "/gp/state/";
  ignore (persistent_registry st);
  regs_line "S11.10" st;
  fresh ();
  ignore (shell_registry st);
  regs_line "S11.11" st;
  fresh ();
  st.project_id <- "proj1";
  ignore (shell_registry st);
  regs_line "S11.12" st;
  fresh ();
  Global_paths.scripted_data := "/gp/data/";
  st.project_id <- "p2";
  let sh = shell_registry st in
  sh.Shell_registry.scripted := [ ("shell.done", Json.Bool false) ];
  ignore (pty_registry st);
  ignore (persistent_registry st);
  (match st.pty with Some r -> r.Pty.scripted := [ ("pty.e", Json.Number "1") ] | None -> ());
  (match st.persistent_pty with
   | Some r -> r.Pty.Persistent.scripted := [ ("ppt.e", Json.Number "2") ]
   | None -> ());
  poll_registries st;
  regs_line "S11.13" st;
  evs_line "S11.14" (drain_events_with_id st)

let ident_line label =
  line
    (label ^ " "
    ^ exn_str (fun () ->
          let id = load_home_identity () in
          Printf.sprintf "seed=%s pub=%s mkdir=[%s] written=%s"
            (hex id.Machine_link.seed) (hex id.Machine_link.public_key)
            (String.concat ";" (List.map esc !Global_paths.mkdir_record))
            (match !home_key_written with None -> "-" | Some w -> hex w)))

let reg_line label (st : state) =
  match st.registry with
  | None -> line (label ^ " registry=-")
  | Some r ->
      line
        (Printf.sprintf
           "%s registry db=%d mode=%s conf=%d listen=%d seed=%s pub=%s entries=%d"
           label r.Machine_link.attached_db
           (match r.Machine_link.relay_mode with
            | Machine_link.Custom_relays -> "custom"
            | Machine_link.Public_relays -> "public")
           r.Machine_link.relay_configures r.Machine_link.listen_calls
           (hex r.Machine_link.identity.Machine_link.seed)
           (hex r.Machine_link.identity.Machine_link.public_key)
           (List.length r.Machine_link.entries))

let s12 () =
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  ident_line "S12.1";
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 31;
  ident_line "S12.2";
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 33;
  ident_line "S12.3";
  fresh ();
  home_key_exists := true;
  home_key_contents := "";
  ident_line "S12.4";
  fresh ();
  set_stream (range_bytes 200 40) false;
  ident_line "S12.5";
  home_key_exists := true;
  home_key_contents := (match !home_key_written with Some w -> w | None -> "");
  ident_line "S12.6";
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  Machine_link.derive_ok := false;
  ident_line "S12.7";
  fresh ();
  set_stream (range_bytes 0 16) true;
  ident_line "S12.8";
  fresh ();
  set_stream (range_bytes 0 10) false;
  ident_line "S12.9";
  fresh ();
  set_stream (range_bytes 0 40) false;
  home_key_create_fail := true;
  ident_line "S12.10";
  fresh ();
  Global_paths.scripted_data := "/gp/data/";
  home_key_exists := true;
  home_key_contents := "short";
  ident_line "S12.11";
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  line ("S12.12 " ^ exn_str (fun () -> ignore (registry_of default_state); "ok"));
  reg_line "S12.13" default_state;
  ignore (registry_of default_state);
  reg_line "S12.14" default_state;
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  attach_db default_state { Sqlite_store.token = 7 };
  ignore (registry_of default_state);
  reg_line "S12.15" default_state;
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  default_state.machine_relays <- Some [ "r1" ];
  ignore (registry_of default_state);
  reg_line "S12.16" default_state;
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  default_state.machine_relays <- Some [];
  ignore (registry_of default_state);
  reg_line "S12.17" default_state;
  fresh ();
  let face_id =
    match Machine_link.identity_of_seed (range_bytes 50 32) with
    | Some id -> id
    | None -> assert false
  in
  let face_reg = Machine_link.make_registry face_id in
  face_reg.Machine_link.entries <-
    [ { Machine_link.name = "solo"; key = Some "k"; connection = None; refused = None; invitation = None } ];
  set_registry default_state face_reg;
  reg_line "S12.18" default_state;
  ignore (registry_of default_state);
  reg_line "S12.19" default_state;
  fresh ();
  attach_db default_state { Sqlite_store.token = 9 };
  let face_reg2 = Machine_link.make_registry face_id in
  set_registry default_state face_reg2;
  reg_line "S12.20" default_state;
  fresh ();
  home_key_exists := true;
  home_key_contents := "tiny";
  line ("S12.21 " ^ exn_str (fun () -> ignore (registry_of default_state); "ok"));
  reg_line "S12.22" default_state

let pair_codes_line label (st : state) codes =
  let parts =
    List.map
      (fun c ->
        Printf.sprintf "%s=%s" (esc c)
          (match Hashtbl.find_opt st.pair_codes c with
           | None -> "-"
           | Some e -> Printf.sprintf "%Lu" (Int64.bits_of_float e)))
      codes
  in
  line
    (Printf.sprintf "%s codes=%d [%s]" label (Hashtbl.length st.pair_codes)
       (String.concat ";" parts))

let pair_req accept =
  req_qh [] (match accept with None -> [] | Some a -> [ ("accept", a) ])

let s13 () =
  fresh ();
  let st = default_state in
  st.pair_denied <- Some "nope";
  resp_line "S13.1" (pair_issue st);
  resp_line "S13.2" (pair_connect st (pair_req (Some "text/html")) [ ("code", "x") ]);
  fresh ();
  st.policies <-
    [
      Json.Object
        [
          ("action", Json.String "experimental.server.pair");
          ("resource", Json.String "*");
          ("effect", Json.String "deny");
          ("message", Json.String "blocked");
        ];
    ];
  resp_line "S13.3" (pair_issue st);
  fresh ();
  st.auth <- { Server_auth.password = Some "pw"; username = "opencode" };
  set_stream (range_bytes 0 64) false;
  let r = pair_issue st in
  resp_line "S13.4" r;
  let code = Server_auth.base64url_encode (range_bytes 0 16) in
  pair_codes_line "S13.5" st [ code ];
  resp_line "S13.6" (pair_connect st (pair_req (Some "text/html,application/xhtml+xml")) [ ("code", code) ]);
  pair_codes_line "S13.7" st [ code ];
  resp_line "S13.8" (pair_connect st (pair_req (Some "application/json")) [ ("code", code) ]);
  pair_codes_line "S13.9" st [ code ];
  resp_line "S13.10" (pair_connect st (pair_req (Some "application/json")) [ ("code", code) ]);
  resp_line "S13.11" (pair_connect st (pair_req None) [ ("code", "unknown") ]);
  resp_line "S13.12" (pair_connect st (pair_req None) []);
  set_stream (range_bytes 16 32) false;
  ignore (pair_issue st);
  let code2 = Server_auth.base64url_encode (range_bytes 16 16) in
  resp_line "S13.13" (pair_connect st (pair_req None) [ ("code", "bad"); ("code", code2) ]);
  pair_codes_line "S13.14" st [ code2 ];
  resp_line "S13.15" (pair_connect st (pair_req None) [ ("code", code2) ]);
  fresh ();
  st.auth <- { Server_auth.password = Some "pw"; username = "opencode" };
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  let code3 = Server_auth.base64url_encode (range_bytes 0 16) in
  set_now_bits (Int64.bits_of_float (1700000000.5 +. 301.));
  resp_line "S13.16" (pair_connect st (pair_req None) [ ("code", code3) ]);
  pair_codes_line "S13.17" st [ code3 ];
  fresh ();
  st.auth <- { Server_auth.password = Some "pw"; username = "opencode" };
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  set_now_bits (Int64.bits_of_float (1700000000.5 +. 300.));
  resp_line "S13.18" (pair_connect st (pair_req None) [ ("code", code3) ]);
  fresh ();
  st.auth <- { Server_auth.password = Some "pw"; username = "opencode" };
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  set_now_bits (Int64.bits_of_float (1700000000.5 +. 299.5));
  resp_line "S13.19" (pair_connect st (pair_req None) [ ("code", code3) ]);
  fresh ();
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  resp_line "S13.20" (pair_connect st (pair_req None) [ ("code", code3) ]);
  pair_codes_line "S13.21" st [ code3 ];
  fresh ();
  st.auth <- { Server_auth.password = Some ""; username = "opencode" };
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  resp_line "S13.22" (pair_connect st (pair_req None) [ ("code", code3) ]);
  fresh ();
  st.auth <- { Server_auth.password = Some "pw"; username = "opencode" };
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  resp_line "S13.23" (pair_connect st (pair_req (Some "x text/html y")) [ ("code", "a b&c") ]);
  resp_line "S13.24" (pair_connect st (pair_req (Some "TEXT/HTML")) [ ("code", code3) ]);
  fresh ();
  st.auth <- { Server_auth.password = Some "pw"; username = "opencode" };
  for i = 0 to 999 do
    Hashtbl.replace st.pair_codes ("c" ^ string_of_int i)
      (if i < 400 then 1700000000.5 -. 10. else 1700000000.5 +. 1000.)
  done;
  set_stream (range_bytes 0 64) false;
  resp_line "S13.25" (pair_issue st);
  pair_codes_line "S13.26" st [ "c0"; "c399"; "c400"; "c999" ];
  resp_line "S13.27" (pair_connect st (pair_req None) [ ("code", "c0") ]);
  resp_line "S13.28" (pair_connect st (pair_req None) [ ("code", "c999") ]);
  fresh ();
  st.auth <- { Server_auth.password = Some "pw"; username = "opencode" };
  for i = 0 to 998 do
    Hashtbl.replace st.pair_codes ("c" ^ string_of_int i) (1700000000.5 -. 10.)
  done;
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  pair_codes_line "S13.29" st [ "c0" ];
  fresh ();
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  set_now_bits (Int64.bits_of_float (1700000000.5 +. 10.));
  set_stream (range_bytes 0 64) false;
  ignore (pair_issue st);
  pair_codes_line "S13.30" st [ code3 ];
  fresh ();
  set_stream (range_bytes 0 16) true;
  line ("S13.31 " ^ exn_str (fun () -> ignore (pair_issue st); "ok"));
  fresh ();
  set_stream (range_bytes 0 8) false;
  line ("S13.32 " ^ exn_str (fun () -> ignore (pair_issue st); "ok"));
  line (Printf.sprintf "S13.33 ttl=%d" pair_ttl_seconds)

let s14 () =
  let names =
    [
      ""; "a"; "ab"; "a1"; "1a"; "-a"; "a-"; "a-b"; "a_b"; "local"; "Local";
      "loca"; "locals"; "aB"; "AB"; "z"; "zz"; String.make 63 'a';
      String.make 64 'a'; "a" ^ String.make 62 'b'; "a" ^ String.make 63 'b';
      "a b"; "a.b"; "a/b"; "\xc3\xa9x"; "a\x7f";
    ]
  in
  List.iteri
    (fun i n ->
      line (Printf.sprintf "S14.1.%d name=%s valid=%s" i (esc n) (b2s (valid_machine_name n))))
    names;
  resp_line "S14.2" (machine_disabled ());
  resp_line "S14.3" (machine_not_found "web-1");
  resp_line "S14.4" (machine_not_found "a\"b");
  resp_line "S14.5" (machine_not_found "a\\b");
  resp_line "S14.6" (machine_not_found "a\nb");
  resp_line "S14.7" (machine_not_found "\xc3\xa9x");
  resp_line "S14.8" (machine_not_found "");
  let infos =
    [
      { name = "m1"; paired = true; online = true };
      { name = "m2"; paired = true; online = false };
      { name = "m3"; paired = false; online = false };
      { name = "m4"; paired = false; online = true };
    ]
  in
  List.iteri
    (fun i m -> line (Printf.sprintf "S14.9.%d info=%s" i (jshow (machine_info m))))
    infos;
  fresh ();
  resp_line "S14.10" (machine_list default_state);
  fresh ();
  default_state.machines_enabled <- true;
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  resp_line "S14.11" (machine_list default_state);
  let reg = registry_of default_state in
  let entry name key connection refused : Machine_link.entry =
    { Machine_link.name; key; connection; refused; invitation = None }
  in
  let conn alive os arch version describe : Machine_link.connection =
    {
      Machine_link.alive;
      hello = { Machine_link.os; arch; home = ""; version };
      describe;
      update_reply = None;
      list_result = Ok [];
      read_result = Ok (Json.Object [], "");
    }
  in
  reg.Machine_link.entries <-
    [
      entry "zeta" None None None;
      entry "alpha" (Some "k")
        (Some (conn true "linux" "x64" (Some "1.2") (Some (Json.Object [ ("type", Json.String "iroh"); ("rtt", Json.Number "5") ]))))
        None;
      entry "mid" (Some "k") (Some (conn true "darwin" "arm64" None None)) None;
      entry "beta" (Some "k") (Some (conn false "linux" "x64" None None))
        (Some (Machine_link.Protocol_mismatch { worker = 3; server = 5 }));
      entry "gamma" None None (Some Machine_link.Protocol_error);
      entry "delta" (Some "k") None None;
      entry "eps" (Some "k") (Some (conn true "win" "x64" (Some "2") None))
        (Some Machine_link.Protocol_error);
      entry "a-1" None None None;
      entry "a1" None None None;
      entry "aa" None None None;
      entry "a" None None None;
    ];
  resp_line "S14.12" (machine_list default_state);
  line (Printf.sprintf "S14.13 invite_ttl=%d" invite_ttl_ms)

(* --- Stage C sections --- *)

let c_fresh () =
  fresh ();
  home_key_exists := true;
  home_key_contents := range_bytes 100 32;
  Machine_link.scripted_now_ms := 1700000000500;
  Machine_link.scripted_secret := range_bytes 200 512;
  Machine_link.scripted_secret_pos := 0;
  Machine_link.calls := []

let c_state () = make_state ~machines_enabled:true ()

let c_state_pw pw = make_state ~password:(Some pw) ~machines_enabled:true ()

let c_req body : Http_server.request =
  { method_ = "POST"; path = "/x"; query = []; headers = []; body }

let c_entry name key connection : Machine_link.entry =
  { Machine_link.name; key; connection; refused = None; invitation = None }

let c_conn ?(alive = true) ?(home = "/home/u") ?(update_reply = None)
    ?(list_result = Ok []) ?(read_result = Ok (Json.Object [], "")) () :
    Machine_link.connection =
  {
    Machine_link.alive;
    hello = { Machine_link.os = "linux"; arch = "x64"; home; version = None };
    describe = None;
    update_reply;
    list_result;
    read_result;
  }

let c_entries label st =
  let reg = registry_of st in
  line
    (Printf.sprintf "%s entries=%d" label
       (List.length reg.Machine_link.entries));
  List.iteri
    (fun i e ->
      line
        (Printf.sprintf "%s e%d name=%s key=%s conn=%s inv=%s" label i
           (esc e.Machine_link.name)
           (b2s (e.Machine_link.key <> None))
           (match e.Machine_link.connection with
            | None -> "-"
            | Some c -> b2s c.Machine_link.alive)
           (match e.Machine_link.invitation with
            | None -> "-"
            | Some (d, x, r) -> Printf.sprintf "%s,%d,%s" (esc d) x (b2s r))))
    reg.Machine_link.entries

let c_calls label =
  line (Printf.sprintf "%s calls=%d" label (List.length !Machine_link.calls));
  List.iteri
    (fun i c -> line (Printf.sprintf "%s c%d %s" label i (esc c)))
    !Machine_link.calls;
  Machine_link.calls := []

let s15 () =
  c_fresh ();
  let off = make_state () in
  resp_line "S15.1" (machine_add off (c_req "{\"name\":\"web-1\"}"));
  let st = c_state () in
  resp_line "S15.2" (machine_add st (c_req "not json"));
  resp_line "S15.3" (machine_add st (c_req "[1,2]"));
  resp_line "S15.4" (machine_add st (c_req ""));
  resp_line "S15.5" (machine_add st (c_req "{}"));
  resp_line "S15.6" (machine_add st (c_req "{\"name\":42}"));
  resp_line "S15.7" (machine_add st (c_req "{\"name\":null}"));
  resp_line "S15.8" (machine_add st (c_req "{\"name\":\"Local\"}"));
  resp_line "S15.9" (machine_add st (c_req "{\"name\":\"1abc\"}"));
  resp_line "S15.10" (machine_add st (c_req "{\"name\":\"a_b\"}"));
  resp_line "S15.11" (machine_add st (c_req "{\"name\":\"a\\\"b\"}"));
  resp_line "S15.12" (machine_add st (c_req "{\"name\":\"a\\\\b\"}"));
  resp_line "S15.13" (machine_add st (c_req "{\"name\":\"a\\nb\"}"));
  resp_line "S15.14" (machine_add st (c_req "{\"name\":\"\xc3\xa9x\"}"));
  resp_line "S15.15" (machine_add st (c_req "{\"name\":\"local\"}"));
  resp_line "S15.16"
    (machine_add st (c_req ("{\"name\":\"" ^ String.make 64 'a' ^ "\"}")));
  resp_line "S15.17"
    (machine_add st (c_req ("{\"name\":\"" ^ String.make 63 'a' ^ "\"}")));
  c_entries "S15.18" st;
  resp_line "S15.19" (machine_add st (c_req "{\"name\":\"ab\"}"));
  resp_line "S15.20" (machine_add st (c_req "{\"name\":\"ab-\"}"));
  resp_line "S15.21" (machine_add st (c_req "{\"name\":\"aa\",\"name\":\"bb\"}"));
  c_entries "S15.22" st;
  resp_line "S15.23" (machine_add st (c_req "{\"name\":\"web-1\"}"));
  c_entries "S15.24" st;
  resp_line "S15.25" (machine_add st (c_req "{\"name\":\"web-1\"}"));
  resp_line "S15.26"
    (machine_add st (c_req "{\"name\":\"web-1\",\"replace\":true}"));
  c_entries "S15.27" st;
  resp_line "S15.28"
    (machine_add st (c_req "{\"name\":\"web-1\",\"replace\":\"yes\"}"));
  resp_line "S15.29"
    (machine_add st
       (c_req
          "{\"name\":\"db-1\",\"reach\":[{\"type\":\"url\",\"url\":\"https://x\"},42,\"s\",[1],null,true,{\"a\":1,\"a\":2}]}"));
  resp_line "S15.30"
    (machine_add st (c_req "{\"name\":\"db-2\",\"reach\":\"x\"}"));
  resp_line "S15.31"
    (machine_add st (c_req "{\"name\":\"db-3\",\"reach\":[]}"));
  let reg = registry_of st in
  reg.Machine_link.entries <-
    reg.Machine_link.entries @ [ c_entry "paired-1" (Some "k") None ];
  resp_line "S15.32" (machine_add st (c_req "{\"name\":\"paired-1\"}"));
  resp_line "S15.33"
    (machine_add st (c_req "{\"name\":\"paired-1\",\"replace\":true}"));
  c_entries "S15.34" st;
  let reach_of n = [ Json.String (String.make n 'x') ] in
  let len_of n =
    Machine_link.Join.encoded_length ~reach:(reach_of n)
      ~expires:1700000300500
  in
  let rec bs lo hi =
    if lo >= hi then lo
    else
      let mid = (lo + hi) / 2 in
      if len_of mid > 4096 then bs lo mid else bs (mid + 1) hi
  in
  let n = bs 0 10000 in
  line
    (Printf.sprintf "S15.35 boundary n=%d len_ok=%d len_over=%d" n
       (Machine_link.Join.encoded_length ~reach:(reach_of (n - 1))
          ~expires:1700000300500)
       (Machine_link.Join.encoded_length ~reach:(reach_of n)
          ~expires:1700000300500));
  let big_body n =
    Json.to_string
      (Json.Object
         [ ("name", Json.String "big-1"); ("reach", Json.Array (reach_of n)) ])
  in
  resp_line "S15.36" (machine_add st (c_req (big_body (n - 1))));
  resp_line "S15.37" (machine_add st (c_req (big_body n)));
  c_entries "S15.38" st;
  Machine_link.scripted_secret := range_bytes 200 10;
  Machine_link.scripted_secret_pos := 0;
  resp_line "S15.39" (machine_add st (c_req "{\"name\":\"short-1\"}"));
  line
    (Printf.sprintf "S15.40 spos=%d" !Machine_link.scripted_secret_pos);
  c_entries "S15.41" st;
  resp_line "S15.42"
    (machine_add st (c_req "  {\"name\":\"ws-1\"}  "));
  home_key_contents := "short";
  let st_bad = c_state () in
  line
    ("S15.43 "
    ^ exn_str (fun () ->
          ignore (machine_add st_bad (c_req "{\"name\":\"web-9\"}"));
          "ok"));
  home_key_contents := range_bytes 100 32

let s16 () =
  c_fresh ();
  let off = make_state () in
  resp_line "S16.1" (machine_remove off [ ("name", "web-1") ]);
  let st = c_state () in
  resp_line "S16.2" (machine_remove st [ ("name", "ghost") ]);
  resp_line "S16.3" (machine_remove st []);
  resp_line "S16.4" (machine_remove st [ ("other", "x") ]);
  let reg = registry_of st in
  let conn = c_conn () in
  reg.Machine_link.entries <-
    [ c_entry "web-1" (Some "k") (Some conn); c_entry "db-1" None None ];
  resp_line "S16.5" (machine_remove st [ ("name", "web-1") ]);
  line
    (Printf.sprintf "S16.6 conn_none=%s"
       (b2s (Machine_link.connection_of reg "web-1" = None)));
  c_entries "S16.7" st;
  resp_line "S16.8" (machine_remove st [ ("name", "web-1") ]);
  resp_line "S16.9"
    (machine_remove st [ ("name", "db-1"); ("name", "web-1") ]);
  c_entries "S16.10" st;
  resp_line "S16.11" (machine_remove st [ ("name", "a\"b") ]);
  let versions =
    [
      "1.2.3"; "0.0.0"; "0.2.0"; "01.2.3"; "1.02.3"; "1.2.03"; "1.2";
      "1.2.3.4"; "1..3"; ".1.2"; "1.2."; ""; "a.b.c"; "1.2.3 "; " 1.2.3";
      "+1.2.3"; "-1.2.3"; "99999999999999999999999.1.2"; "1.2.3\n";
      "\xd9\xa1.2.3"; "1.2.3\r"; "00.0.0"; "0.00.0"; "10.20.30"; "1.2.3\x00";
      "."; ".."; "1.2.3. "; "v1.2.3";
    ]
  in
  List.iteri
    (fun i v ->
      line
        (Printf.sprintf "S16.12.%d v=%s valid=%s" i (esc v)
           (b2s (valid_version v))))
    versions

let s17 () =
  c_fresh ();
  let off = make_state () in
  resp_line "S17.1" (machine_update off (c_req "{}") [ ("name", "web-1") ]);
  let st = c_state () in
  resp_line "S17.2" (machine_update st (c_req "junk") [ ("name", "web-1") ]);
  resp_line "S17.3"
    (machine_update st (c_req "{\"version\":\"1.2\"}") [ ("name", "ghost") ]);
  resp_line "S17.4"
    (machine_update st (c_req "{\"version\":\"01.2.3\"}")
       [ ("name", "web-1") ]);
  resp_line "S17.5" (machine_update st (c_req "{}") [ ("name", "ghost") ]);
  resp_line "S17.6" (machine_update st (c_req "{}") []);
  let reg = registry_of st in
  reg.Machine_link.entries <-
    [
      c_entry "off-1" (Some "k") None;
      c_entry "dead-1" (Some "k") (Some (c_conn ~alive:false ()));
    ];
  resp_line "S17.7" (machine_update st (c_req "{}") [ ("name", "off-1") ]);
  resp_line "S17.8" (machine_update st (c_req "{}") [ ("name", "dead-1") ]);
  let set_reply reply =
    reg.Machine_link.entries <-
      [ c_entry "web-1" (Some "k") (Some (c_conn ~update_reply:reply ())) ]
  in
  set_reply None;
  resp_line "S17.9"
    (machine_update st (c_req "{\"version\":\"1.2.3\",\"mode\":\"fast\"}")
       [ ("name", "web-1") ]);
  c_calls "S17.10";
  set_reply
    (Some
       (Json.Object
          [
            ("ok", Json.Bool true);
            ("state", Json.String "restarting");
            ("runningProcesses", Json.Number "3");
            ("activeForwards", Json.Array [ Json.String "f1" ]);
          ]));
  resp_line "S17.11"
    (machine_update st (c_req "{\"version\":\"2.0.1\"}") [ ("name", "web-1") ]);
  c_calls "S17.12";
  set_reply (Some (Json.Object [ ("ok", Json.Bool true) ]));
  resp_line "S17.13" (machine_update st (c_req "{}") [ ("name", "web-1") ]);
  c_calls "S17.14";
  set_reply
    (Some
       (Json.Object
          [
            ("ok", Json.Bool true);
            ("state", Json.Number "42");
            ("runningProcesses", Json.Null);
          ]));
  resp_line "S17.15"
    (machine_update st (c_req "{\"version\":\"0.0.0\"}") [ ("name", "web-1") ]);
  set_reply
    (Some
       (Json.Object
          [
            ("ok", Json.Bool false);
            ("message", Json.String "no space left");
          ]));
  resp_line "S17.16" (machine_update st (c_req "{}") [ ("name", "web-1") ]);
  set_reply (Some (Json.Object [ ("ok", Json.Bool false) ]));
  resp_line "S17.17" (machine_update st (c_req "{}") [ ("name", "web-1") ]);
  set_reply (Some (Json.Object [ ("state", Json.String "x") ]));
  resp_line "S17.18" (machine_update st (c_req "{}") [ ("name", "web-1") ]);
  set_reply (Some (Json.Object [ ("ok", Json.String "true") ]));
  resp_line "S17.19" (machine_update st (c_req "{}") [ ("name", "web-1") ]);
  set_reply (Some (Json.Array []));
  resp_line "S17.20" (machine_update st (c_req "{}") [ ("name", "web-1") ]);
  set_reply
    (Some
       (Json.Object
          [ ("ok", Json.Bool false); ("message", Json.Number "42") ]));
  resp_line "S17.21" (machine_update st (c_req "{}") [ ("name", "web-1") ]);
  set_reply (Some (Json.Object [ ("ok", Json.Bool true) ]));
  resp_line "S17.22"
    (machine_update st (c_req "{\"version\":null,\"mode\":42}")
       [ ("name", "web-1") ]);
  c_calls "S17.23";
  resp_line "S17.24"
    (machine_update st (c_req "{\"version\":\"3.4.5\",\"mode\":\"\"}")
       [ ("name", "web-1") ]);
  c_calls "S17.25";
  set_reply
    (Some
       (Json.Object
          [
            ("ok", Json.Bool true);
            ("activeForwards", Json.Number "2");
            ("runningProcesses", Json.Number "1");
          ]));
  resp_line "S17.26" (machine_update st (c_req "{}") [ ("name", "web-1") ])

let s18 () =
  let paths =
    [
      "web-1:/etc/passwd"; "web-1:~/x"; "web-1:~"; "web-1:"; "web-1:relative";
      ":/x"; "a:/x"; "wrk_abc:/x"; "wrk_:/x"; "wrk_a:/x"; "LOCAL:/x";
      "local:/x"; "web-1:/a:b"; "web-1:/a\x00b"; "web-1"; ""; "web-1: /x";
      "w:/"; String.make 63 'a' ^ ":/x"; String.make 64 'a' ^ ":/x";
      "wrk_" ^ String.make 100 'a' ^ ":/x"; "web-1:~/"; "web-1:/"; "web-1:~x";
      "web-1::/x"; "-a:/x"; "a-:/x"; "9a:/x"; "wrk_1:/x"; "xwrk_1:/x";
    ]
  in
  List.iteri
    (fun i p ->
      line
        (Printf.sprintf "S18.1.%d p=%s -> %s" i (esc p)
           (match parse_machine_path p with
            | None -> "-"
            | Some (m, r) -> esc m ^ "," ^ esc r)))
    paths;
  let conn = c_conn ~home:"/home/u" () in
  let rests = [ "~"; "~/"; "~/x/y"; "/abs"; "~x"; ""; "/"; "~//x" ] in
  List.iteri
    (fun i r ->
      line
        (Printf.sprintf "S18.2.%d rest=%s -> %s" i (esc r)
           (esc (resolve_machine_path conn r))))
    rests;
  let conn2 = c_conn ~home:"" () in
  List.iteri
    (fun i r ->
      line
        (Printf.sprintf "S18.3.%d rest=%s -> %s" i (esc r)
           (esc (resolve_machine_path conn2 r))))
    [ "~"; "~/x"; "/a" ];
  let conn3 = c_conn ~home:"/home/u/" () in
  line (Printf.sprintf "S18.4 -> %s" (esc (resolve_machine_path conn3 "~/x")));
  let ferr kind message : Machine_link.fs_error =
    { kind; message; actual = None }
  in
  let cases =
    [
      ("File", ferr "not_found" "gone");
      ("Directory", ferr "wrong_kind" "is file");
      ("File", ferr "Not_Found" "gone");
      ("File", ferr "failed" "EACCES: denied");
      ("File", ferr "failed" "open failed: Permission denied");
      ("File", ferr "failed" "PERMISSION DENIED");
      ("File", ferr "failed" "access is denied (5)");
      ("File", ferr "failed" "EPERM");
      ("File", ferr "failed" "xepermy");
      ("File", ferr "failed" "permission");
      ("File", ferr "failed" "disk full");
      ("File", ferr "failed" "");
      ("File", ferr "" "weird");
      ("Directory", ferr "failed" "eacces");
      ("File", ferr "failed" "Access Is Denied");
      ("File", ferr "failed" "permission  denied");
    ]
  in
  List.iteri
    (fun i (k, e) ->
      resp_line
        (Printf.sprintf "S18.5.%d" i)
        (machine_file_error "web-1" "web-1:/x" k e))
    cases;
  resp_line "S18.6"
    (machine_file_error "m\"1" "t\"x" "File" (ferr "failed" "boom"))

let s19 () =
  c_fresh ();
  let off = make_state () in
  resp_line "S19.1"
    (machine_file_ticket off (req_qh [ ("path", "web-1:/x") ] []));
  let st = c_state () in
  resp_line "S19.2" (machine_file_ticket st (req_qh [] []));
  resp_line "S19.3" (machine_file_ticket st (req_qh [ ("path", "nope") ] []));
  resp_line "S19.4"
    (machine_file_ticket st (req_qh [ ("path", "web-1:/etc/passwd") ] []));
  resp_line "S19.5"
    (machine_file_ticket st (req_qh [ ("path", "web-1:~/a b+c%d") ] []));
  resp_line "S19.6"
    (machine_file_ticket st
       (req_qh [ ("path", "web-1:/caf\xc3\xa9?x=1&y=2") ] []));
  resp_line "S19.7"
    (machine_file_ticket st (req_qh [ ("path", "web-1:/a\x7fb\x01c") ] []));
  resp_line "S19.8"
    (machine_file_ticket st (req_qh [ ("path", "web-1:/-_.~09azAZ") ] []));
  resp_line "S19.9"
    (machine_file_ticket st
       (req_qh [ ("path", "bad"); ("path", "web-1:/x") ] []));
  resp_line "S19.10"
    (machine_file_ticket st
       (req_qh [ ("path", "web-1:/x"); ("path", "bad") ] []));
  let stp = c_state_pw "pw" in
  resp_line "S19.11"
    (machine_file_ticket stp (req_qh [ ("path", "web-1:/etc/passwd") ] []));
  resp_line "S19.12"
    (machine_file_ticket stp (req_qh [ ("path", "web-1:/etc/passwd") ] []));
  resp_line "S19.13"
    (machine_file_ticket stp (req_qh [ ("path", "web-1:~/a b") ] []));
  let ste = c_state_pw "" in
  resp_line "S19.14"
    (machine_file_ticket ste (req_qh [ ("path", "web-1:/x") ] []));
  set_now_bits 0x41d954fc40000000L;
  resp_line "S19.15"
    (machine_file_ticket stp (req_qh [ ("path", "web-1:/x") ] []));
  set_now_bits 0x41d954fc40200000L

let s20 () =
  c_fresh ();
  let off = make_state () in
  resp_line "S20.1"
    (machine_file off (req_qh [ ("path", "web-1:/x") ] []) ~list:false);
  resp_line "S20.2"
    (machine_file off (req_qh [ ("path", "web-1:/x") ] []) ~list:true);
  let st = c_state () in
  resp_line "S20.3"
    (machine_file st (req_qh [ ("path", "nope") ] []) ~list:false);
  resp_line "S20.4"
    (machine_file st (req_qh [ ("path", "ghost:/x") ] []) ~list:false);
  let reg = registry_of st in
  reg.Machine_link.entries <- [ c_entry "off-1" (Some "k") None ];
  resp_line "S20.5"
    (machine_file st (req_qh [ ("path", "off-1:/x") ] []) ~list:true);
  let items =
    [
      ("b.txt", "file"); ("docs", "directory"); ("a.txt", "file");
      ("link", "symlink"); ("Zdir", "directory"); ("adir", "directory");
      ("A.txt", "file"); ("weird", "socket"); ("b.txt", "file");
      ("10", "file"); ("2", "file");
    ]
  in
  let set_conn ?list_result ?read_result ?home () =
    reg.Machine_link.entries <-
      [
        c_entry "web-1" (Some "k")
          (Some (c_conn ?list_result ?read_result ?home ()));
      ]
  in
  set_conn ~list_result:(Ok items) ();
  resp_line "S20.6"
    (machine_file st (req_qh [ ("path", "web-1:/home/u") ] []) ~list:true);
  c_calls "S20.7";
  resp_line "S20.8"
    (machine_file st (req_qh [ ("path", "web-1:/") ] []) ~list:true);
  resp_line "S20.9"
    (machine_file st (req_qh [ ("path", "web-1:~") ] []) ~list:true);
  resp_line "S20.10"
    (machine_file st (req_qh [ ("path", "web-1:~/docs") ] []) ~list:true);
  c_calls "S20.11";
  set_conn ~list_result:(Ok []) ();
  resp_line "S20.12"
    (machine_file st (req_qh [ ("path", "web-1:/empty") ] []) ~list:true);
  let ferr kind message : Machine_link.fs_error =
    { kind; message; actual = None }
  in
  set_conn ~list_result:(Error (ferr "not_found" "gone")) ();
  resp_line "S20.13"
    (machine_file st (req_qh [ ("path", "web-1:/gone") ] []) ~list:true);
  set_conn ~list_result:(Error (ferr "wrong_kind" "is file")) ();
  resp_line "S20.14"
    (machine_file st (req_qh [ ("path", "web-1:/f") ] []) ~list:true);
  set_conn ~list_result:(Error (ferr "failed" "EACCES")) ();
  resp_line "S20.15"
    (machine_file st (req_qh [ ("path", "web-1:/secret") ] []) ~list:true);
  set_conn ~list_result:(Error (ferr "failed" "io error")) ();
  resp_line "S20.16"
    (machine_file st (req_qh [ ("path", "web-1:/io") ] []) ~list:true);
  set_conn
    ~read_result:
      (Ok (Json.Object [ ("size", Json.Number "4") ], "data"))
    ();
  resp_line "S20.17"
    (machine_file st (req_qh [ ("path", "web-1:/home/u/f.txt") ] [])
       ~list:false);
  c_calls "S20.18";
  set_conn ~read_result:(Ok (Json.Object [], range_bytes 0 256)) ();
  resp_line "S20.19"
    (machine_file st (req_qh [ ("path", "web-1:/bin") ] []) ~list:false);
  set_conn ~read_result:(Ok (Json.Object [], "x")) ();
  resp_line "S20.20"
    (machine_file st (req_qh [ ("path", "web-1:/a\"b") ] []) ~list:false);
  resp_line "S20.21"
    (machine_file st (req_qh [ ("path", "web-1:/a\\b") ] []) ~list:false);
  resp_line "S20.22"
    (machine_file st (req_qh [ ("path", "web-1:/") ] []) ~list:false);
  resp_line "S20.23"
    (machine_file st (req_qh [ ("path", "web-1:~") ] []) ~list:false);
  set_conn ~read_result:(Ok (Json.Object [], "x")) ~home:"/" ();
  resp_line "S20.24"
    (machine_file st (req_qh [ ("path", "web-1:~") ] []) ~list:false);
  set_conn ~read_result:(Ok (Json.Object [], "x")) ~home:"" ();
  resp_line "S20.25"
    (machine_file st (req_qh [ ("path", "web-1:~") ] []) ~list:false);
  set_conn ~read_result:(Error (ferr "not_found" "gone")) ();
  resp_line "S20.26"
    (machine_file st (req_qh [ ("path", "web-1:/gone") ] []) ~list:false);
  set_conn ~read_result:(Error (ferr "failed" "Permission denied")) ();
  resp_line "S20.27"
    (machine_file st (req_qh [ ("path", "web-1:/secret") ] []) ~list:false);
  let stp = c_state_pw "pw" in
  let regp = registry_of stp in
  regp.Machine_link.entries <-
    [
      c_entry "web-1" (Some "k")
        (Some
           (c_conn
              ~read_result:(Ok (Json.Object [], "secret-data"))
              ~list_result:(Ok [ ("f", "file") ])
              ()));
    ];
  resp_line "S20.28"
    (machine_file stp
       (req_qh [ ("path", "web-1:/x"); ("ticket", "bogus") ] [])
       ~list:false);
  let ticket =
    match
      Server_auth.issue_file_ticket stp.auth ~path:"web-1:/x"
        ~now_ms:(now_ms ())
    with
    | Some (t, _) -> t
    | None -> ""
  in
  resp_line "S20.29"
    (machine_file stp
       (req_qh [ ("path", "web-1:/x"); ("ticket", ticket) ] [])
       ~list:false);
  resp_line "S20.30"
    (machine_file stp
       (req_qh [ ("path", "web-1:/y"); ("ticket", ticket) ] [])
       ~list:false);
  resp_line "S20.31"
    (machine_file stp (req_qh [ ("path", "web-1:/x") ] []) ~list:false);
  resp_line "S20.32"
    (machine_file stp
       (req_qh [ ("path", "web-1:/x"); ("ticket", "bogus") ] [])
       ~list:true);
  set_now_bits 0x41d954ffc4600000L;
  resp_line "S20.33"
    (machine_file stp
       (req_qh [ ("path", "web-1:/x"); ("ticket", ticket) ] [])
       ~list:false);
  set_now_bits 0x41d954ffc3e00000L;
  resp_line "S20.34"
    (machine_file stp
       (req_qh [ ("path", "web-1:/x"); ("ticket", ticket) ] [])
       ~list:false);
  set_now_bits 0x41d954ffc4000000L;
  resp_line "S20.35"
    (machine_file stp
       (req_qh [ ("path", "web-1:/x"); ("ticket", ticket) ] [])
       ~list:false);
  set_now_bits 0x41d954fc40200000L;
  resp_line "S20.36"
    (machine_file stp
       (req_qh [ ("path", "nope"); ("ticket", "bogus") ] [])
       ~list:false);
  set_conn ~read_result:(Ok (Json.Object [], "open")) ();
  resp_line "S20.37"
    (machine_file st
       (req_qh [ ("path", "web-1:/x"); ("ticket", "bogus") ] [])
       ~list:false);
  c_calls "S20.38"

let () =
  s1 ();
  s2 ();
  s3 ();
  s4 ();
  s5 ();
  s6 ();
  s6b ();
  s6c ();
  s6d ();
  s7 ();
  s7b ();
  s8 ();
  s8b ();
  s9 ();
  s10 ();
  s11 ();
  s12 ();
  s13 ();
  s14 ();
  s15 ();
  s16 ();
  s17 ();
  s18 ();
  s19 ();
  s20 ()
