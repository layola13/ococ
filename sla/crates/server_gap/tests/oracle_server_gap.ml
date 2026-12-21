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
  configure ~db:{ Sqlite_store.token = 7; path = ":memory:" } ();
  state_lines "S5.8" default_state;
  fresh ();
  hook_record := true;
  configure ~db:{ Sqlite_store.token = 9; path = ":memory:" } ();
  configure ~db:{ Sqlite_store.token = 11; path = ":memory:" } ();
  state_lines "S5.9" default_state;
  fresh ();
  default_state.registry <- Some (Machine_link.make_registry_face ());
  configure ~db:{ Sqlite_store.token = 5; path = ":memory:" } ();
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
    ~db:{ Sqlite_store.token = 42; path = ":memory:" } ~machine_relays:(Some [ "relay-a" ])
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
  attach_db st21 { Sqlite_store.token = 3; path = ":memory:" };
  state_lines "S5.21" st21;
  fresh ();
  set_stream (range_bytes 0 64) false;
  scripted_urandom_pos := 16;
  hook_record := true;
  let st22 = make_state ~directory:"/cwd" () in
  st22.registry <- Some (Machine_link.make_registry_face ());
  attach_db st22 { Sqlite_store.token = 4; path = ":memory:" };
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
  attach_db default_state { Sqlite_store.token = 7; path = ":memory:" };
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
  attach_db default_state { Sqlite_store.token = 9; path = ":memory:" };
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

(* --- Stage D sections --- *)

let d_fresh () =
  fresh ();
  vfs_entries := [];
  Sqlite_store.exec_log := [];
  Sqlite_store.exec_error := None;
  Sqlite_store.query_log := [];
  Sqlite_store.query_rows := [];
  Sqlite_store.query_error := None;
  Sqlite_store.cred_entries := [];
  Sqlite_store.cred_error := None;
  Sqlite_store.cred_log := [];
  Credential.scripted_id_counter := 0;
  Kv.store := [];
  Kv.log := []

let d_state () = make_state ~directory:"/cwd" ()

let d_db path = { Sqlite_store.token = 5; path }

let d_set_db st path = st.db <- Some (d_db path)

let doi = function None -> "-" | Some n -> string_of_int n

let cols_dump label st =
  let names = Hashtbl.fold (fun k _ acc -> k :: acc) st.collections [] in
  let names = List.sort compare names in
  line
    (Printf.sprintf "%s cols=%d counter=%d" label (List.length names)
       st.counter);
  List.iter
    (fun name ->
      let items = !(collection st name) in
      line
        (Printf.sprintf "%s col %s n=%d [%s]" label (esc name)
           (List.length items)
           (String.concat ";" (List.map jshow items))))
    names

let exec_dump label =
  line
    (Printf.sprintf "%s exec=%d" label (List.length !Sqlite_store.exec_log));
  List.iteri
    (fun i s -> line (Printf.sprintf "%s x%d %s" label i (esc s)))
    !Sqlite_store.exec_log;
  Sqlite_store.exec_log := []

let query_dump label =
  line
    (Printf.sprintf "%s queries=%d" label
       (List.length !Sqlite_store.query_log));
  List.iteri
    (fun i (cols, rest) ->
      line
        (Printf.sprintf "%s q%d cols=[%s] rest=%s" label i
           (String.concat ";" (List.map esc cols))
           (esc rest)))
    !Sqlite_store.query_log;
  Sqlite_store.query_log := []

let fs_dump label =
  let entries =
    List.sort (fun a b -> compare a.vpath b.vpath) !vfs_entries
  in
  line (Printf.sprintf "%s fs=%d" label (List.length entries));
  List.iter
    (fun e ->
      line
        (Printf.sprintf "%s f %s %s" label (esc e.vpath)
           (if e.vis_dir then "dir" else "file " ^ esc e.vcontents)))
    entries

let d_route op : Protocol.route =
  {
    Protocol.group = "g";
    method_ = "GET";
    operation = op;
    path = "/x";
    experimental = false;
  }

let resp_opt_line label = function
  | None -> line (label ^ " none")
  | Some r -> resp_line label r

let jo fields = Json.Object fields
let js s = Json.String s
let jn s = Json.Number s
let jid id = jo [ ("id", js id) ]

let s21 () =
  d_fresh ();
  let st = d_state () in
  cols_dump "S21.1" st;
  seed st "skill" [ jid "s1"; jid "s2" ];
  cols_dump "S21.2" st;
  line (Printf.sprintf "S21.3 find=%s" (oj (find_item st "skill" "s1")));
  line (Printf.sprintf "S21.4 find=%s" (oj (find_item st "skill" "zz")));
  line (Printf.sprintf "S21.5 find=%s" (oj (find_item st "nope" "s1")));
  cols_dump "S21.6" st;
  line
    (Printf.sprintf "S21.7 item_id=%s"
       (os_ (item_id (jo [ ("id", jn "42") ]))));
  line (Printf.sprintf "S21.8 item_id=%s" (os_ (item_id (jo []))));
  line (Printf.sprintf "S21.9 item_id=%s" (os_ (item_id (js "x"))));
  line
    (Printf.sprintf "S21.10 item_id=%s"
       (os_ (item_id (jo [ ("id", js "a"); ("id", js "b") ]))));
  seed st "dup"
    [
      jo [ ("id", js "x"); ("v", jn "1") ];
      jo [ ("id", js "x"); ("v", jn "2") ];
      jid "y";
    ];
  line (Printf.sprintf "S21.11 find=%s" (oj (find_item st "dup" "x")));
  seed st "skill" [ jid "s9" ];
  cols_dump "S21.12" st;
  line (Printf.sprintf "S21.13 next=%s" (esc (next_id st "item")));
  line (Printf.sprintf "S21.14 next=%s" (esc (next_id st "")));
  st.counter <- 4611686018427387903;
  line
    (Printf.sprintf "S21.15 next=%s counter=%d" (esc (next_id st "w"))
       st.counter);
  line
    (Printf.sprintf "S21.16 next=%s counter=%d" (esc (next_id st "w"))
       st.counter);
  line
    (Printf.sprintf "S21.17 with_id=%s"
       (jshow
          (with_id
             (jo [ ("a", jn "1"); ("id", js "old"); ("b", jn "2") ])
             "new")));
  line
    (Printf.sprintf "S21.18 with_id=%s"
       (jshow (with_id (Json.Array [ jn "1" ]) "x")));
  line
    (Printf.sprintf "S21.19 with_id=%s"
       (jshow (with_id (jo [ ("id", js "a"); ("id", js "b") ]) "n")));
  line (Printf.sprintf "S21.20 with_id=%s" (jshow (with_id (jo []) "e")));
  line
    (Printf.sprintf "S21.21 merge=%s"
       (jshow
          (merge
             (jo [ ("b", jn "9"); ("c", jn "3") ])
             (jo [ ("a", jn "1"); ("b", jn "2") ]))));
  line
    (Printf.sprintf "S21.22 merge=%s"
       (jshow
          (merge (jo [ ("a", jn "9"); ("a", jn "8") ]) (jo [ ("a", jn "1") ]))));
  line
    (Printf.sprintf "S21.23 merge=%s"
       (jshow
          (merge (jo [ ("x", jn "1"); ("x", jn "2") ]) (jo [ ("a", jn "1") ]))));
  line
    (Printf.sprintf "S21.24 merge=%s"
       (jshow (merge (js "s") (jo [ ("a", jn "1") ]))));
  line
    (Printf.sprintf "S21.25 merge=%s"
       (jshow (merge (jo [ ("a", jn "1") ]) (jn "7"))));
  line
    (Printf.sprintf "S21.26 merge=%s"
       (jshow (merge (jo []) (jo [ ("a", jn "1") ]))));
  line
    (Printf.sprintf "S21.27 merge=%s"
       (jshow (merge (jo [ ("a", jn "1") ]) (jo []))));
  let st2 = d_state () in
  seed st2 "skill" [ jid "k1" ];
  let rows_line label st req =
    line
      (Printf.sprintf "%s rows=%s" label (jshow (Json.Array (skill_rows st req))))
  in
  rows_line "S21.28" st2 (req_qh [ ("location[directory]", "/other") ] []);
  set_skill st2 0;
  rows_line "S21.29" st2 (req_qh [ ("location[directory]", "/other") ] []);
  rows_line "S21.30" st2 (req_qh [ ("location[directory]", "/cwd") ] []);
  rows_line "S21.31" st2 (req_qh [] []);
  set_skill st2 1;
  rows_line "S21.32" st2 (req_qh [ ("location[directory]", "/other") ] []);
  let st3 = d_state () in
  rows_line "S21.33" st3 (req_qh [] []);
  cols_dump "S21.34" st3;
  set_policies st [ policy "a.b" "r" "deny" ];
  line
    (Printf.sprintf "S21.35 policies=%s"
       (jshow (Json.Array st.policies)));
  set_flags st (jo [ ("x", jn "1") ]);
  line (Printf.sprintf "S21.36 flags=%s" (jshow st.flags));
  set_migration_status st (fun () -> jo [ ("v", jn "2") ]);
  line
    (Printf.sprintf "S21.37 mig=%s"
       (match st.migration_status with
       | Some f -> jshow (f ())
       | None -> "-"));
  cols_dump "S21.38" st

let s22 () =
  d_fresh ();
  let st = d_state () in
  line
    (Printf.sprintf "S22.1 sql_text=%s"
       (esc (Sqlite_store.sql_text "abc")));
  line
    (Printf.sprintf "S22.2 sql_text=%s" (esc (Sqlite_store.sql_text "")));
  line
    (Printf.sprintf "S22.3 sql_text=%s"
       (esc (Sqlite_store.sql_text (bytes_of_list [ 0; 255; 10; 39 ]))));
  line (Printf.sprintf "S22.4 opt=%s" (esc (sql_text_opt None)));
  line (Printf.sprintf "S22.5 opt=%s" (esc (sql_text_opt (Some "a'b"))));
  line (Printf.sprintf "S22.6 int=%s" (esc (sql_int_opt None)));
  line (Printf.sprintf "S22.7 int=%s" (esc (sql_int_opt (Some (-5)))));
  line (Printf.sprintf "S22.8 json=%s" (esc (sql_json_opt None)));
  line
    (Printf.sprintf "S22.9 json=%s"
       (esc (sql_json_opt (Some (jo [ ("a", jn "1") ])))));
  line (Printf.sprintf "S22.10 parse=%s" (oj (parse_json_opt None)));
  line
    (Printf.sprintf "S22.11 parse=%s"
       (oj (parse_json_opt (Some "{\"a\":1}"))));
  line (Printf.sprintf "S22.12 parse=%s" (oj (parse_json_opt (Some "bad"))));
  line (Printf.sprintf "S22.13 parse=%s" (oj (parse_json_opt (Some " 42 "))));
  line (Printf.sprintf "S22.14 parse=%s" (oj (parse_json_opt (Some ""))));
  let if_case label payload =
    line (Printf.sprintf "%s int_field=%s" label (doi (int_field payload "n")))
  in
  if_case "S22.15" (jo [ ("n", jn "42") ]);
  if_case "S22.16" (jo [ ("n", jn "1.5") ]);
  if_case "S22.17" (jo [ ("n", jn "-0") ]);
  if_case "S22.18" (jo [ ("n", jn "9007199254740991") ]);
  if_case "S22.19" (jo [ ("n", jn "9007199254740992") ]);
  if_case "S22.20" (jo [ ("n", jn "9007199254740993") ]);
  if_case "S22.21" (jo [ ("n", jn "1e3") ]);
  if_case "S22.22" (jo [ ("n", js "42") ]);
  if_case "S22.23" (jo []);
  if_case "S22.24" (jo [ ("n", jn "-9223372036854775808") ]);
  if_case "S22.25" (jo [ ("n", jn "2.5e1") ]);
  if_case "S22.26" (jo [ ("n", jn "0.5") ]);
  if_case "S22.27" (jo [ ("n", jn "nan") ]);
  if_case "S22.28" (jo [ ("n", jn "inf") ]);
  if_case "S22.29" (jo [ ("n", jn "1e999") ]);
  if_case "S22.30" (jo [ ("n", jn "-9007199254740991") ]);
  line
    (Printf.sprintf "S22.31 time=%s"
       (doi (time_field (jo [ ("time", jo [ ("created", jn "5") ]) ]) "created")));
  line
    (Printf.sprintf "S22.32 time=%s"
       (doi (time_field (jo [ ("time", jn "5") ]) "created")));
  line (Printf.sprintf "S22.33 time=%s" (doi (time_field (jo []) "created")));
  line
    (Printf.sprintf "S22.34 time=%s"
       (doi
          (time_field (jo [ ("time", jo [ ("created", js "x") ]) ]) "created")));
  line (Printf.sprintf "S22.35 data_dir=%s" (esc (data_dir st)));
  d_set_db st ":memory:";
  line (Printf.sprintf "S22.36 data_dir=%s" (esc (data_dir st)));
  d_set_db st "/var/db/app.db";
  line (Printf.sprintf "S22.37 data_dir=%s" (esc (data_dir st)));
  d_set_db st "rel.db";
  line (Printf.sprintf "S22.38 data_dir=%s" (esc (data_dir st)));
  st.db <- None;
  Global_paths.scripted_data := "/alt";
  line (Printf.sprintf "S22.39 data_dir=%s" (esc (data_dir st)));
  Global_paths.scripted_data := "/gp/data";
  exec_db st "X";
  exec_dump "S22.40";
  d_set_db st "/var/db/app.db";
  exec_db st "SELECT 1";
  exec_dump "S22.41";
  Sqlite_store.exec_error := Some (Sqlite_store.Sqlite_error "boom");
  exec_db st "SELECT 2";
  exec_dump "S22.42";
  let er_case label =
    line
      (Printf.sprintf "%s result=%s" label
         (match exec_db_result st "S" with
         | Ok () -> "ok"
         | Error m -> "error " ^ esc m));
    Sqlite_store.exec_log := []
  in
  er_case "S22.43";
  Sqlite_store.exec_error := Some (Sqlite_store.Not_found "id9");
  er_case "S22.44";
  Sqlite_store.exec_error := Some (Sqlite_store.Decode_error "dec");
  er_case "S22.45";
  Sqlite_store.exec_error := Some (Sqlite_store.Invalid "inv");
  er_case "S22.46";
  Sqlite_store.exec_error := None;
  er_case "S22.47";
  st.db <- None;
  er_case "S22.48"

let s23 () =
  d_fresh ();
  fs_dump "S23.1";
  mkdir_p "/a/b/c";
  fs_dump "S23.2";
  mkdir_p "/a/b/c";
  fs_dump "S23.3";
  mkdir_p "/";
  mkdir_p ".";
  mkdir_p "";
  fs_dump "S23.4";
  mkdir_p "rel/x";
  fs_dump "S23.5";
  write_file "/a/b/f.txt" "hi";
  fs_dump "S23.6";
  line (Printf.sprintf "S23.7 read=%s" (os_ (read_file_opt "/a/b/f.txt")));
  write_file "/a/b/f.txt" "yo";
  line (Printf.sprintf "S23.8 read=%s" (os_ (read_file_opt "/a/b/f.txt")));
  line (Printf.sprintf "S23.9 read=%s" (os_ (read_file_opt "/a/b/no")));
  line (Printf.sprintf "S23.10 read=%s" (os_ (read_file_opt "/a/b")));
  write_file "/new/deep/g" "g";
  fs_dump "S23.11";
  line
    ("S23.12 "
    ^ exn_str (fun () ->
          write_file "/a" "x";
          "ok"));
  line
    ("S23.13 "
    ^ exn_str (fun () ->
          write_file "" "x";
          "ok"));
  line
    ("S23.14 "
    ^ exn_str (fun () ->
          write_file "/a/b/f.txt/sub" "x";
          "ok"));
  mkdir_p "/a/b/f.txt/sub";
  fs_dump "S23.15";
  remove_tree "/a/b";
  fs_dump "S23.16";
  remove_tree "/missing";
  fs_dump "S23.17";
  write_file "/rel/f" "r";
  remove_tree "/rel/f";
  fs_dump "S23.18";
  remove_tree "";
  fs_dump "S23.19";
  write_file "keep.txt" "k";
  remove_tree "/";
  fs_dump "S23.20";
  let sid label s =
    line (Printf.sprintf "%s safe=%s" label (b2s (safe_id s)))
  in
  sid "S23.21" "a1";
  sid "S23.22" "";
  sid "S23.23" ".";
  sid "S23.24" "..";
  sid "S23.25" "a/b";
  sid "S23.26" (bytes_of_list [ 97; 0; 98 ]);
  sid "S23.27" "...";
  sid "S23.28" "a b";
  sid "S23.29" (bytes_of_list [ 0 ]);
  let dn label s =
    line (Printf.sprintf "%s dirname=%s" label (esc (Filename.dirname s)))
  in
  dn "S23.30" "";
  dn "S23.31" ".";
  dn "S23.32" "/";
  dn "S23.33" "a";
  dn "S23.34" "a/";
  dn "S23.35" "a/b";
  dn "S23.36" "a/b/";
  dn "S23.37" "/a";
  dn "S23.38" "//a";
  dn "S23.39" "a//b";
  dn "S23.40" "a/.";
  dn "S23.41" "a/..";
  dn "S23.42" "..";
  dn "S23.43" "../a";
  dn "S23.44" "./a";
  dn "S23.45" "a/./b";
  mkdir_p "/o";
  write_file "/o/b" "1";
  write_file "/o/a" "2";
  mkdir_p "/o/c";
  line
    (Printf.sprintf "S23.46 readdir=[%s]"
       (String.concat ";" (List.map esc (Array.to_list (vfs_readdir "/o")))));
  write_file "/o/b" "9";
  line
    (Printf.sprintf "S23.47 readdir=[%s]"
       (String.concat ";" (List.map esc (Array.to_list (vfs_readdir "/o")))));
  remove_tree "/o";
  fs_dump "S23.48"

let s24 () =
  d_fresh ();
  set_now_bits 0x41d954fc40200000L;
  let st = make_state ~directory:"/cwd" ~project_id:"proj0" () in
  ensure_project st "" "/d";
  exec_dump "S24.1";
  d_set_db st "/data/app.db";
  ensure_project st "p1" "/work";
  exec_dump "S24.2";
  ensure_project st "" "/work";
  exec_dump "S24.3";
  let st2 = d_state () in
  persist_artifact st2 (jo [ ("info", jid "a0") ]);
  exec_dump "S24.4";
  fs_dump "S24.4";
  let full =
    jo
      [
        ( "info",
          jo
            [
              ("id", js "a1");
              ("provider", js "web");
              ("sessionID", js "s1");
              ("title", js "T");
              ("entry", js "e.html");
              ("url", js "u");
              ("visibility", js "pub");
              ( "time",
                jo [ ("created", jn "11"); ("updated", jn "22") ] );
            ] );
        ("projectID", js "p9");
        ("directory", js "/dir9");
        ("destination", js "dst");
        ("manifest", jo [ ("spa", Json.Bool true) ]);
        ("receipt", jo [ ("ok", jn "1") ]);
        ( "files",
          jo
            [
              ("index.html", js "<h>");
              ("css/s.css", js "c{}");
              ("skip/../x", js "no");
              ("a//b", js "no");
              ("/abs", js "no");
              ("n", jn "42");
              ("empty", js "");
            ] );
      ]
  in
  persist_artifact st full;
  exec_dump "S24.5";
  fs_dump "S24.5";
  persist_artifact st
    (jo
       [
         ("info", jid "a1");
         ("files", jo [ ("only.txt", js "o") ]);
       ]);
  exec_dump "S24.6";
  fs_dump "S24.6";
  persist_artifact st (jid "a2");
  exec_dump "S24.7";
  persist_artifact st (jo [ ("info", jo [ ("title", js "x") ]) ]);
  exec_dump "S24.8";
  persist_artifact st (js "x");
  exec_dump "S24.9";
  persist_artifact st
    (jo
       [
         ("info", jid "a/b");
         ("files", jo [ ("f", js "1") ]);
       ]);
  exec_dump "S24.10";
  fs_dump "S24.10";
  persist_artifact st (jo [ ("info", jid "..") ]);
  exec_dump "S24.11";
  persist_artifact st (jo [ ("info", jid "") ]);
  exec_dump "S24.12";
  line
    ("S24.13 "
    ^ exn_str (fun () ->
          persist_artifact st
            (jo
               [
                 ("info", jid "a3");
                 ("files", jo [ (".", js "dot") ]);
               ]);
          "ok"));
  exec_dump "S24.13";
  fs_dump "S24.13";
  persist_artifact st
    (jo
       [
         ("info", jid "a4");
         ("manifest", jn "42");
         ("files", jo [ ("x/./y", js "dot"); ("z/", js "no") ]);
       ]);
  exec_dump "S24.14";
  fs_dump "S24.14";
  persist_artifact st
    (jo
       [
         ( "info",
           jo
             [
               ("id", js "a5");
               ("time", jo [ ("created", jn "7") ]);
             ] );
       ]);
  exec_dump "S24.15";
  persist_artifact st
    (jo [ ("info", jid "a6"); ("projectID", js "") ]);
  exec_dump "S24.16";
  Sqlite_store.exec_error := Some (Sqlite_store.Sqlite_error "down");
  persist_artifact st
    (jo
       [
         ("info", jid "a7");
         ("files", jo [ ("f.txt", js "v") ]);
       ]);
  exec_dump "S24.17";
  fs_dump "S24.17";
  Sqlite_store.exec_error := None

let s25 () =
  d_fresh ();
  let st = d_state () in
  d_set_db st "/data/app.db";
  write_file "/data/artifacts/a1/index.html" "H";
  write_file "/data/artifacts/a1/sub/deep.txt" "D";
  write_file "/data/artifacts/a1/a.txt" "A";
  mkdir_p "/data/artifacts/a1/emptydir";
  write_file "/data/artifacts/a1/z.bin" "";
  write_file "/data/evil/secret" "S";
  write_file "/data/artifacts/a9" "file";
  let row id proj sess dir prov title entry url vis dest manifest receipt
      created updated =
    [
      Some id; Some proj; sess; Some dir; Some prov; Some title; Some entry;
      Some url; vis; dest; manifest; receipt; Some created; Some updated;
    ]
  in
  Sqlite_store.query_rows :=
    [
      row "a1" "p1" (Some "s1") "/d1" "web" "T" "e" "u" (Some "pub")
        (Some "dst") (Some "{\"spa\":true}") (Some "{\"r\":1}") "11" "22";
      row "a2" "p2" None "/d2" "local" "" "" "" None None None None "33" "44";
      row "a3" "p3" None "/d3" "local" "t" "e" "u" None None (Some "not json")
        (Some "[1]") "55" "66";
      [
        Some "a4"; None; None; Some "/d4"; Some "local"; Some "t"; Some "e";
        Some "u"; None; None; None; None; Some "1"; Some "2";
      ];
      [ Some "a5" ];
      row "a6" "p6" None "/d6" "local" "t" "e" "u" None None None None "1" "2"
      @ [ Some "extra" ];
      row "../evil" "p7" None "/d7" "local" "t" "e" "u" None None None None "7"
        "8";
      row "a9" "p9" None "/d9" "local" "t" "e" "u" None None None None "9" "10";
    ];
  load_artifacts st (d_db "/data/app.db");
  query_dump "S25.1";
  cols_dump "S25.1" st;
  seed st "artifact" [ jid "keep" ];
  Sqlite_store.query_error := Some (Sqlite_store.Sqlite_error "qfail");
  load_artifacts st (d_db "/data/app.db");
  query_dump "S25.2";
  cols_dump "S25.2" st;
  Sqlite_store.query_error := None;
  Sqlite_store.query_rows := [];
  load_artifacts st (d_db "/data/app.db");
  cols_dump "S25.3" st;
  Sqlite_store.query_rows :=
    [ row "a1" "p1" None "/d1" "web" "T" "e" "u" None None None None "11" "22" ];
  load_artifacts st (d_db "/data/app.db");
  cols_dump "S25.4" st;
  delete_artifact st "a1";
  exec_dump "S25.5";
  fs_dump "S25.5";
  delete_artifact st "../evil";
  exec_dump "S25.6";
  fs_dump "S25.6";
  write_file "/data/artifacts/a2/f" "x";
  st.db <- None;
  delete_artifact st "a2";
  exec_dump "S25.7";
  fs_dump "S25.7";
  d_set_db st "/data/app.db";
  delete_artifact st "ghost";
  exec_dump "S25.8";
  fs_dump "S25.8"

let s26 () =
  d_fresh ();
  let se label op =
    line (Printf.sprintf "%s strip=%s" label (esc (strip_experimental op)))
  in
  se "S26.1" "experimental.artifact.get";
  se "S26.2" "experimental.";
  se "S26.3" "experimental";
  se "S26.4" "experimentalx.a";
  se "S26.5" "";
  se "S26.6" "experimental.a";
  resp_line "S26.7" (not_found "artifact.get" "a1");
  resp_line "S26.8" (not_found "automation.run" "u1");
  resp_line "S26.9" (not_found "blob.get" "b1");
  resp_line "S26.10" (not_found "project.get" "p1");
  resp_line "S26.11" (not_found "shell.get" "s1");
  resp_line "S26.12" (not_found "pty.get" "t1");
  resp_line "S26.13" (not_found "persistentPty.get" "t2");
  resp_line "S26.14" (not_found "push.get" "d1");
  resp_line "S26.15" (not_found "skill.get" "k1");
  resp_line "S26.16" (not_found "plugin.get" "g1");
  resp_line "S26.17" (not_found "mcp.get" "m1");
  resp_line "S26.18" (not_found "integration.get" "i1");
  resp_line "S26.19" (not_found "permission.get" "pm1");
  resp_line "S26.20" (not_found "form.get" "f1");
  set_rand [ 0; 1; 2; 3; 4; 5; 6; 7 ];
  resp_line "S26.21" (not_found "unknown.op" "x1");
  set_rand [ 8; 9; 10; 11; 12; 13; 14; 15 ];
  resp_line "S26.22" (not_found "artifact" "x2");
  set_rand [ 15; 14; 13; 12; 11; 10; 9; 8 ];
  resp_line "S26.23" (not_found "artifactx.get" "x3");
  set_rand [ 1; 1; 1; 1; 1; 1; 1; 1 ];
  resp_line "S26.24" (not_found "pty" "x4");
  set_rand [ 2; 2; 2; 2; 2; 2; 2; 2 ];
  resp_line "S26.25" (not_found "persistentPty" "x5");
  resp_line "S26.26" (not_found "experimental.artifact.get" "a9");
  set_rand [ 3; 3; 3; 3; 3; 3; 3; 3 ];
  resp_line "S26.27" (not_found "shellx.get" "x6");
  resp_line "S26.28" (not_found "artifact.get" "a\"b");
  set_rand [];
  line
    ("S26.29 "
    ^ exn_str (fun () ->
          ignore (not_found "unknown.op" "x7");
          "ok"));
  set_rand [ 16 ];
  line
    ("S26.30 "
    ^ exn_str (fun () ->
          ignore (not_found "unknown.op" "x8");
          "ok"));
  let cn label op =
    line (Printf.sprintf "%s name=%s" label (esc (collection_name op)))
  in
  cn "S26.31" "permission.saved.list";
  cn "S26.32" "permission.saved.remove";
  cn "S26.33" "permission.request.get";
  cn "S26.34" "permission.request.list";
  cn "S26.35" "experimental.permission.saved.list";
  cn "S26.36" "artifact.get";
  cn "S26.37" "nodot";
  cn "S26.38" ".x";
  cn "S26.39" "";
  cn "S26.40" "a.b.c";
  cn "S26.41" "permission.saved.get";
  let ip label params =
    line (Printf.sprintf "%s id=%s" label (os_ (id_param params)))
  in
  ip "S26.42" [ ("id", "i1") ];
  ip "S26.43" [ ("name", "n1"); ("id", "i1") ];
  ip "S26.44" [ ("artifactID", "a1"); ("id", "i1") ];
  ip "S26.45" [ ("id", "first"); ("id", "second") ];
  ip "S26.46" [ ("other", "x") ];
  ip "S26.47" [];
  ip "S26.48" [ ("server", "srv"); ("skillID", "k") ];
  ip "S26.49" [ ("name", "") ]

let s27 () =
  d_fresh ();
  let st = d_state () in
  seed st "thing" [ jo [ ("id", js "t1"); ("v", jn "1") ]; jid "t2" ];
  seed st "skill" [ jid "k1"; jid "k2"; jo [ ("name", js "noid") ] ];
  seed st "integration"
    [
      jid "i1";
      jo
        [
          ("id", js "i2");
          ("metadata", jo [ ("source", js "mcp") ]);
        ];
      jo
        [
          ("id", js "i3");
          ("metadata", jo [ ("source", js "web") ]);
        ];
      jo [ ("metadata", jo [ ("source", js "mcp") ]) ];
    ];
  seed st "permission_saved" [ jid "p1" ];
  let req = req_qh [] [] in
  resp_opt_line "S27.1" (crud st req (d_route "thing.list") [] ~wrap:data);
  resp_opt_line "S27.2"
    (crud st req (d_route "thing.providers") [] ~wrap:data);
  resp_opt_line "S27.3"
    (crud st req (d_route "thing.list") [] ~wrap:(location_data st));
  resp_opt_line "S27.4" (crud st req (d_route "skill.list") [] ~wrap:data);
  st.policies <- [ policy "skill.use" "k2" "deny" ];
  resp_opt_line "S27.5" (crud st req (d_route "skill.list") [] ~wrap:data);
  st.policies <- [ policy "skill.use" "*" "deny" ];
  resp_opt_line "S27.6" (crud st req (d_route "skill.list") [] ~wrap:data);
  set_skill st 0;
  resp_opt_line "S27.7"
    (crud st
       (req_qh [ ("location[directory]", "/other") ] [])
       (d_route "skill.list") [] ~wrap:data);
  resp_opt_line "S27.8" (crud st req (d_route "skill.list") [] ~wrap:data);
  st.policies <-
    [
      policy "integration.connect" "i1" "deny";
      policy "integration.connect" "i2" "deny";
    ];
  resp_opt_line "S27.9"
    (crud st req (d_route "integration.list") [] ~wrap:data);
  st.policies <- [ policy "skill.use" "*" "deny" ];
  resp_opt_line "S27.10"
    (crud st req (d_route "experimental.skill.list") [] ~wrap:data);
  resp_opt_line "S27.11" (crud st req (d_route "thing.bogus") [] ~wrap:data);
  resp_opt_line "S27.12" (crud st req (d_route "fresh.bogus") [] ~wrap:data);
  cols_dump "S27.12" st;
  resp_opt_line "S27.13" (crud st req (d_route "list") [] ~wrap:data);
  resp_opt_line "S27.14" (crud st req (d_route ".list") [] ~wrap:data);
  resp_opt_line "S27.15" (crud st req (d_route "thing.") [] ~wrap:data);
  resp_opt_line "S27.16" (crud st req (d_route "a.b.list") [] ~wrap:data);
  resp_opt_line "S27.17"
    (crud st req (d_route "permission.saved.list") [] ~wrap:data);
  cols_dump "S27.18" st

let s28 () =
  d_fresh ();
  let st = d_state () in
  seed st "thing"
    [
      jo [ ("id", js "t1"); ("v", jn "1") ];
      jo [ ("id", js "t1"); ("v", jn "2") ];
      jo [ ("id", js "t2"); ("v", jn "3") ];
    ];
  let post body = c_req body in
  resp_opt_line "S28.1"
    (crud st (post "{\"id\":\"t3\",\"v\":9}") (d_route "thing.create") []
       ~wrap:data);
  cols_dump "S28.1" st;
  resp_opt_line "S28.2"
    (crud st (post "{\"v\":10}") (d_route "thing.create") [] ~wrap:data);
  resp_opt_line "S28.3"
    (crud st (post "{\"id\":\"\"}") (d_route "thing.create") [] ~wrap:data);
  resp_opt_line "S28.4"
    (crud st (post "not json") (d_route "thing.create") [] ~wrap:data);
  resp_opt_line "S28.5"
    (crud st (post "[1]") (d_route "thing.create") [] ~wrap:data);
  resp_opt_line "S28.6"
    (crud st (post "{\"id\":\"t4\"}") (d_route "thing.add") [] ~wrap:data);
  resp_opt_line "S28.7"
    (crud st (post "") (d_route "thing.get") [ ("id", "t1") ] ~wrap:data);
  resp_opt_line "S28.8"
    (crud st (post "") (d_route "thing.get")
       [ ("thingID", "t2"); ("name", "t2") ]
       ~wrap:data);
  set_rand [ 0; 1; 2; 3; 4; 5; 6; 7 ];
  resp_opt_line "S28.9"
    (crud st (post "") (d_route "thing.get") [ ("id", "ghost") ] ~wrap:data);
  resp_opt_line "S28.10"
    (crud st (post "") (d_route "thing.get") [] ~wrap:data);
  resp_opt_line "S28.11"
    (crud st (post "") (d_route "artifact.get") [ ("artifactID", "a9") ]
       ~wrap:data);
  resp_opt_line "S28.12"
    (crud st (post "{\"v\":99,\"extra\":1}") (d_route "thing.update")
       [ ("id", "t1") ] ~wrap:data);
  cols_dump "S28.12" st;
  set_rand [ 4; 4; 4; 4; 4; 4; 4; 4 ];
  resp_opt_line "S28.13"
    (crud st (post "{\"v\":1}") (d_route "thing.update") [ ("id", "ghost") ]
       ~wrap:data);
  resp_opt_line "S28.14"
    (crud st (post "bad") (d_route "thing.update") [] ~wrap:data);
  resp_opt_line "S28.15"
    (crud st (post "{\"v\":1}") (d_route "thing.update") [] ~wrap:data);
  resp_opt_line "S28.16"
    (crud st (post "{\"id\":\"changed\",\"v\":5}") (d_route "thing.update")
       [ ("id", "t2") ] ~wrap:data);
  cols_dump "S28.16" st;
  set_rand [ 5; 5; 5; 5; 5; 5; 5; 5 ];
  resp_opt_line "S28.17"
    (crud st (post "") (d_route "thing.get") [ ("id", "t2") ] ~wrap:data);
  resp_opt_line "S28.18"
    (crud st (post "") (d_route "thing.get") [ ("id", "changed") ]
       ~wrap:data);
  resp_opt_line "S28.19"
    (crud st (post "") (d_route "thing.remove") [ ("id", "t1") ] ~wrap:data);
  cols_dump "S28.19" st;
  set_rand [ 6; 6; 6; 6; 6; 6; 6; 6 ];
  resp_opt_line "S28.20"
    (crud st (post "") (d_route "thing.remove") [ ("id", "t1") ] ~wrap:data);
  resp_opt_line "S28.21"
    (crud st (post "") (d_route "thing.delete") [ ("id", "thing_2") ]
       ~wrap:data);
  resp_opt_line "S28.22"
    (crud st (post "") (d_route "thing.remove") [] ~wrap:data);
  resp_opt_line "S28.23"
    (crud st (post "{\"id\":\"px\"}") (d_route "permission.saved.create") []
       ~wrap:data);
  resp_opt_line "S28.24"
    (crud st (post "{\"v\":1,\"v\":2}") (d_route "thing.update")
       [ ("id", "changed") ] ~wrap:data);
  resp_opt_line "S28.25"
    (crud st (post "{\"id\":42}") (d_route "thing.create") [] ~wrap:data);
  resp_opt_line "S28.26"
    (crud st (post "{\"id\":\"t5\"}") (d_route "thing.create") []
       ~wrap:(location_data st));
  cols_dump "S28.27" st


(* --- Stage E sections --- *)

let res_line label = function
  | Ok () -> line (label ^ " ok")
  | Error m -> line (label ^ " error " ^ esc m)

let kv_dump label =
  let entries =
    List.sort (fun (a, _) (b, _) -> String.compare a b) !Kv.store
  in
  line (Printf.sprintf "%s kv=%d" label (List.length entries));
  List.iter
    (fun (key, text) ->
      line
        (Printf.sprintf "%s k %s %s" label (esc key)
           (match Kv.parse_opt text with
            | Some value -> jshow value
            | None -> "-")))
    entries;
  let sorted_log = List.sort String.compare !Kv.log in
  line (Printf.sprintf "%s kvlog=%d" label (List.length sorted_log));
  List.iter (fun l -> line (label ^ " kl " ^ esc l)) sorted_log;
  Kv.log := []

let cred_dump label =
  line
    (Printf.sprintf "%s credlog=%d" label
       (List.length !Sqlite_store.cred_log));
  List.iter
    (fun l -> line (label ^ " cl " ^ esc l))
    !Sqlite_store.cred_log;
  Sqlite_store.cred_log := [];
  line
    (Printf.sprintf "%s creds=%s" label
       (jshow
          (Json.Array
             (List.map Credential.entry_to_json !Sqlite_store.cred_entries))))

let push_dump label st =
  line (label ^ " settings=" ^ jshow st.push_settings);
  let devices =
    List.sort
      (fun a b -> String.compare a.id b.id)
      (Hashtbl.fold (fun _ d acc -> d :: acc) st.push_devices [])
  in
  line (Printf.sprintf "%s devices=%d" label (List.length devices));
  List.iter
    (fun d ->
      line (label ^ " dev " ^ jshow (push_device_stored_json d)))
    devices;
  let bells =
    List.sort
      (fun (a, _) (b, _) -> String.compare a b)
      (Hashtbl.fold (fun k v acc -> (k, v) :: acc) st.push_session_bells [])
  in
  line (Printf.sprintf "%s bells=%d" label (List.length bells));
  List.iter
    (fun (k, v) -> line (label ^ " bell " ^ esc k ^ " " ^ jshow v))
    bells

let auto_full =
  jo
    [
      ("id", js "au1");
      ("projectID", js "p1");
      ("sessionID", js "s1");
      ("directory", js "/d1");
      ("name", js "Nightly");
      ("trigger", jo [ ("kind", js "cron"); ("expr", js "0 0 * * *") ]);
      ("tz", js "Asia/Shanghai");
      ("action", jo [ ("prompt", js "go") ]);
      ("status", js "paused");
      ("nextDueAt", jn "1000");
      ("expiresAt", jn "2000");
      ("runCount", jn "3");
      ("failures", jn "1");
      ("lastRunAt", jn "900");
      ("lastMessageID", js "m1");
      ("lastOutcome", js "ok");
      ("lastOutput", js "done");
      ("timeout", js "30s");
      ("retryAt", jn "950");
      ("state", jo [ ("cursor", jn "7") ]);
      ("eventPosition", jo [ ("seq", jn "42") ]);
      ("time", jo [ ("created", jn "111"); ("updated", jn "222") ]);
    ]

let s29 () =
  d_fresh ();
  let st = d_state () in
  persist_automation st auto_full;
  exec_dump "S29.1";
  d_set_db st "/data/app.db";
  persist_automation st auto_full;
  exec_dump "S29.2";
  persist_automation st (jo [ ("name", js "noid") ]);
  exec_dump "S29.3";
  persist_automation st (jo [ ("id", jn "42") ]);
  exec_dump "S29.4";
  persist_automation st (jid "au2");
  exec_dump "S29.5";
  persist_automation st
    (jo
       [
         ("id", js "au3");
         ("projectID", js "");
         ("directory", js "");
         ("name", jn "5");
         ("trigger", js "raw");
         ("action", Json.Bool true);
         ("status", js "");
         ("nextDueAt", jn "1.5");
         ("runCount", jn "-2");
         ("failures", js "x");
         ("state", Json.Null);
         ("time", jo [ ("created", jn "1.5"); ("updated", js "u") ]);
       ]);
  exec_dump "S29.6";
  persist_automation st
    (jo
       [
         ("id", js "a'b\"c");
         ("projectID", js "p'x");
         ("directory", js "/d\195\169");
         ("name", js "caf\195\169");
         ("nextDueAt", jn "9007199254740993");
         ("expiresAt", jn "1e3");
         ("runCount", jn "0");
         ("time", jn "5");
       ]);
  exec_dump "S29.7";
  st.project_id <- "proj9";
  st.directory <- "/work9";
  persist_automation st (jid "au4");
  exec_dump "S29.8";
  Sqlite_store.exec_error := Some (Sqlite_store.Sqlite_error "down");
  persist_automation st auto_full;
  exec_dump "S29.9";
  Sqlite_store.exec_error := None;
  delete_automation st "au1";
  exec_dump "S29.10";
  delete_automation st "";
  exec_dump "S29.11";
  st.db <- None;
  delete_automation st "au1";
  exec_dump "S29.12"

let auto_row id proj sess dir name trig tz act status ndue exp runs fails
    lrun lmsg lout loutput tout retry state_json epos created updated =
  [
    Some id; Some proj; sess; Some dir; Some name; trig; Some tz; act;
    Some status; ndue; exp; Some runs; fails; lrun; lmsg; lout; loutput;
    tout; retry; state_json; epos; Some created; Some updated;
  ]

let s30 () =
  d_fresh ();
  let st = d_state () in
  d_set_db st "/data/app.db";
  Sqlite_store.query_rows :=
    [
      auto_row "au1" "p1" (Some "s1") "/d1" "Nightly"
        (Some "{\"kind\":\"cron\"}") "UTC" (Some "{\"prompt\":\"go\"}")
        "active" (Some "1000") (Some "2000") "3" (Some "1") (Some "900")
        (Some "m1") (Some "ok") (Some "done") (Some "30s") (Some "950")
        (Some "{\"cursor\":7}") (Some "{\"seq\":42}") "111" "222";
      auto_row "au2" "p2" None "/d2" "" None "Asia/Shanghai" None "paused"
        None None "0" (Some "0") None None None None None None None None
        "333" "444";
      auto_row "au3" "p3" None "/d3" "x" (Some "not json") "UTC"
        (Some "[1]") "active" (Some "1.5") None "2" (Some "") None None None
        None None None (Some "null") (Some "42") "555" "666";
      [
        None; Some "p4"; None; Some "/d4"; Some "x"; None; Some "UTC"; None;
        Some "active"; None; None; Some "0"; None; None; None; None; None;
        None; None; None; None; Some "1"; Some "2";
      ];
      [ Some "short" ];
      auto_row "au6" "p6" None "/d6" "y" None "UTC" None "active" None None
        "1" None None None None None None None None None "7" "8"
      @ [ Some "extra" ];
      [
        Some "au7"; Some "p7"; None; Some "/d7"; Some "z"; None; None; None;
        Some "active"; None; None; Some "0"; None; None; None; None; None;
        None; None; None; None; Some "9"; Some "10";
      ];
    ];
  load_automations st (d_db "/data/app.db");
  query_dump "S30.1";
  cols_dump "S30.1" st;
  seed st "automation" [ jid "keep" ];
  Sqlite_store.query_error := Some (Sqlite_store.Sqlite_error "qfail");
  load_automations st (d_db "/data/app.db");
  query_dump "S30.2";
  cols_dump "S30.2" st;
  Sqlite_store.query_error := None;
  Sqlite_store.query_rows := [];
  load_automations st (d_db "/data/app.db");
  cols_dump "S30.3" st

let secret_full =
  jo
    [
      ("id", js "sec1");
      ("name", js "API_KEY");
      ("scope", js "project");
      ("projectID", js "p1");
      ("value", js "v1");
      ("timeCreated", jn "100");
      ("timeUpdated", jn "200");
    ]

let s31 () =
  d_fresh ();
  let st = d_state () in
  let sk label scope proj =
    line
      (Printf.sprintf "%s scope_key=%s" label
         (esc (secret_scope_key scope proj)))
  in
  sk "S31.1" "global" (Some "p1");
  sk "S31.2" "project" (Some "p1");
  sk "S31.3" "project" None;
  sk "S31.4" "" (Some "");
  sk "S31.5" "Global" None;
  res_line "S31.6" (persist_secret st secret_full);
  exec_dump "S31.6";
  d_set_db st "/data/app.db";
  res_line "S31.7" (persist_secret st secret_full);
  exec_dump "S31.7";
  res_line "S31.8"
    (persist_secret st
       (jo
          [
            ("id", js "sec2"); ("name", js "TOKEN"); ("scope", js "global");
            ("value", js "v2");
          ]));
  exec_dump "S31.8";
  res_line "S31.9"
    (persist_secret st
       (jo
          [
            ("id", js "sec3"); ("name", js "K"); ("scope", js "project");
            ("projectID", js ""); ("value", js "");
            ("timeCreated", jn "1.5"); ("timeUpdated", js "x");
          ]));
  exec_dump "S31.9";
  res_line "S31.10"
    (persist_secret st
       (jo [ ("name", js "N"); ("scope", js "global"); ("value", js "v") ]));
  res_line "S31.11"
    (persist_secret st
       (jo [ ("id", js "i"); ("scope", js "global"); ("value", js "v") ]));
  res_line "S31.12"
    (persist_secret st
       (jo [ ("id", js "i"); ("name", js "N"); ("value", js "v") ]));
  res_line "S31.13"
    (persist_secret st
       (jo [ ("id", js "i"); ("name", js "N"); ("scope", js "global") ]));
  res_line "S31.14"
    (persist_secret st
       (jo
          [
            ("id", jn "9"); ("name", js "N"); ("scope", js "global");
            ("value", js "v");
          ]));
  exec_dump "S31.14";
  Sqlite_store.exec_error := Some (Sqlite_store.Sqlite_error "down");
  res_line "S31.15" (persist_secret st secret_full);
  exec_dump "S31.15";
  res_line "S31.16"
    (persist_secret st
       (jo
          [
            ("id", js "sec4"); ("name", js "G"); ("scope", js "global");
            ("value", js "v4");
          ]));
  exec_dump "S31.16";
  Sqlite_store.exec_error := Some (Sqlite_store.Not_found "row9");
  res_line "S31.17"
    (persist_secret st
       (jo
          [
            ("id", js "sec5"); ("name", js "G"); ("scope", js "global");
            ("value", js "v5");
          ]));
  Sqlite_store.exec_error := None;
  st.db <- None;
  res_line "S31.18"
    (persist_secret st (jo [ ("name", js "only") ]));
  d_set_db st "/data/app.db";
  res_line "S31.19"
    (delete_secret st ~name:(Some "API_KEY") ~scope:(Some "project")
       ~project_id:(Some "p1"));
  exec_dump "S31.19";
  res_line "S31.20"
    (delete_secret st ~name:(Some "TOKEN") ~scope:(Some "global")
       ~project_id:None);
  exec_dump "S31.20";
  res_line "S31.21"
    (delete_secret st ~name:None ~scope:(Some "global") ~project_id:None);
  res_line "S31.22"
    (delete_secret st ~name:(Some "X") ~scope:None ~project_id:(Some "p1"));
  exec_dump "S31.22";
  Sqlite_store.query_rows :=
    [
      [
        Some "sec1"; Some "API_KEY"; Some "project"; Some "p1"; Some "v1";
        Some "100"; Some "200";
      ];
      [
        Some "sec2"; Some "TOKEN"; Some "global"; None; Some "v2";
        Some "300"; Some "400";
      ];
      [
        Some "sec3"; Some "K"; Some "project"; Some ""; Some "";
        Some "1.5"; Some "x";
      ];
      [ Some "sec4"; Some "N"; Some "global"; None; None; Some "1"; Some "2" ];
      [ Some "short" ];
    ];
  res_line "S31.23" (load_secrets st (d_db "/data/app.db"));
  query_dump "S31.23";
  cols_dump "S31.23" st;
  Sqlite_store.query_error := Some (Sqlite_store.Sqlite_error "qfail");
  res_line "S31.24" (load_secrets st (d_db "/data/app.db"));
  Sqlite_store.query_error := Some (Sqlite_store.Not_found "gone");
  res_line "S31.25" (load_secrets st (d_db "/data/app.db"));
  Sqlite_store.query_error := Some (Sqlite_store.Decode_error "bad row");
  res_line "S31.26" (load_secrets st (d_db "/data/app.db"));
  Sqlite_store.query_error := Some (Sqlite_store.Invalid "nope");
  res_line "S31.27" (load_secrets st (d_db "/data/app.db"));
  Sqlite_store.query_error := None;
  Sqlite_store.query_rows := [];
  res_line "S31.28" (load_secrets st (d_db "/data/app.db"));
  cols_dump "S31.28" st

let cred_key meta =
  Credential.Key { key = "sk-test"; metadata = meta }

let s32 () =
  d_fresh ();
  let st = d_state () in
  line
    ("S32.1 entry="
    ^ jshow
        (credential_entry_json
           {
             Credential.id = "c1";
             integration_id = "int1";
             label = "main";
             active = true;
             value = cred_key None;
           }));
  line
    ("S32.2 entry="
    ^ jshow
        (credential_entry_json
           {
             Credential.id = "c2";
             integration_id = "int2";
             label = "oauth";
             active = false;
             value =
               Credential.OAuth
                 {
                   method_id = "m1";
                   refresh = "r1";
                   access = "a1";
                   expires = 123456;
                   metadata =
                     Some [ ("team", js "t1"); ("team", js "t2") ];
                 };
           }));
  line
    ("S32.3 entry="
    ^ jshow
        (credential_entry_json
           {
             Credential.id = "c3";
             integration_id = "int3";
             label = "ext";
             active = true;
             value =
               Credential.External
                 { method_id = "m2"; metadata = Some [] };
           }));
  line
    ("S32.4 value="
    ^ jshow
        (Credential.value_to_json
           (Credential.OAuth
              {
                method_id = "m3";
                refresh = "";
                access = "";
                expires = 0;
                metadata = None;
              })));
  Sqlite_store.cred_entries :=
    [
      {
        Credential.id = "c1";
        integration_id = "int1";
        label = "main";
        active = true;
        value = cred_key None;
      };
      {
        Credential.id = "c2";
        integration_id = "int2";
        label = "oauth";
        active = false;
        value =
          Credential.OAuth
            {
              method_id = "m1";
              refresh = "r1";
              access = "a1";
              expires = 123456;
              metadata = Some [ ("team", js "t1"); ("team", js "t2") ];
            };
      };
    ];
  res_line "S32.5" (load_credentials st (d_db "/data/app.db"));
  cred_dump "S32.5";
  cols_dump "S32.5" st;
  Sqlite_store.cred_error := Some (Sqlite_store.Sqlite_error "cfail");
  res_line "S32.6" (load_credentials st (d_db "/data/app.db"));
  Sqlite_store.cred_error := Some (Sqlite_store.Not_found "c9");
  res_line "S32.7" (load_credentials st (d_db "/data/app.db"));
  Sqlite_store.cred_error := None;
  res_line "S32.8" (sync_credentials st);
  cred_dump "S32.8";
  d_set_db st "/data/app.db";
  res_line "S32.9" (sync_credentials st);
  cols_dump "S32.9" st;
  res_line "S32.10"
    (store_connect_credential st ~integration_id:"int1" ~label:None
       (cred_key (Some [ ("form", js "x") ])));
  cred_dump "S32.10";
  cols_dump "S32.10" st;
  res_line "S32.11"
    (store_connect_credential st ~integration_id:"int9"
       ~label:(Some "work")
       (Credential.External { method_id = "m9"; metadata = None }));
  cred_dump "S32.11";
  cols_dump "S32.11" st;
  Sqlite_store.cred_error := Some (Sqlite_store.Invalid "dup");
  res_line "S32.12"
    (store_connect_credential st ~integration_id:"int1" ~label:None
       (cred_key None));
  cred_dump "S32.12";
  Sqlite_store.cred_error := None;
  st.db <- None;
  seed st "credential"
    [
      jo
        [
          ("id", js "old1"); ("integrationID", js "int1");
          ("label", js "old"); ("active", Json.Bool true);
          ("value", Credential.value_to_json (cred_key None));
        ];
      jo
        [
          ("id", js "other"); ("integrationID", js "int2");
          ("active", Json.Bool true);
        ];
      jo [ ("id", js "noint") ];
      js "raw";
      jo
        [
          ("id", js "old2"); ("integrationID", js "int1");
          ("active", Json.Bool false); ("active", Json.Bool true);
        ];
    ];
  res_line "S32.13"
    (store_connect_credential st ~integration_id:"int1" ~label:None
       (cred_key (Some [ ("a", jn "1") ])));
  cols_dump "S32.13" st;
  res_line "S32.14"
    (store_connect_credential st ~integration_id:"int2"
       ~label:(Some "second")
       (Credential.OAuth
          {
            method_id = "m7";
            refresh = "rr";
            access = "aa";
            expires = 42;
            metadata = None;
          }));
  cols_dump "S32.14" st;
  res_line "S32.15"
    (store_connect_credential st ~integration_id:"fresh" ~label:None
       (Credential.External { method_id = "mx"; metadata = Some [] }));
  cols_dump "S32.15" st

let mk_device id name platform =
  {
    id;
    name;
    platform;
    callback_url = "https://cb/" ^ id;
    phone_key = "pk-" ^ id;
    server_key = "sk-" ^ id;
    secret = "sec-" ^ id;
    expires_at = 5000;
    default_level = "all";
    paused = false;
    sessions = [ ("s1", js "on") ];
    created = 100;
    updated = 200;
  }

let s33 () =
  d_fresh ();
  let st = d_state () in
  let d1 =
    {
      (mk_device "dev1" "Phone" "ios") with
      expires_at = 777;
      default_level = "mentions";
      paused = true;
      sessions = [ ("s1", js "on"); ("s2", jn "3"); ("s1", js "off") ];
      created = 11;
      updated = 22;
    }
  in
  line ("S33.1 stored=" ^ jshow (push_device_stored_json d1));
  let d2 = mk_device "dev2" "" "android" in
  d2.sessions <- [];
  line ("S33.2 stored=" ^ jshow (push_device_stored_json d2));
  persist_push st;
  kv_dump "S33.3";
  d_set_db st "/data/app.db";
  Hashtbl.replace st.push_devices "dev1" d1;
  Hashtbl.replace st.push_devices "dev2" d2;
  Hashtbl.replace st.push_session_bells "sess1" (jo [ ("bell", jn "1") ]);
  Hashtbl.replace st.push_session_bells "sess2" (js "ring");
  st.push_settings <- jo [ ("paused", Json.Bool true); ("level", js "x") ];
  Kv.set (d_db "/data/app.db") "push:device:ghost" (jid "ghost");
  Kv.set (d_db "/data/app.db") "push:device:dev1" (jid "stale");
  Kv.set (d_db "/data/app.db") "push:device:" (jid "empty");
  Kv.set (d_db "/data/app.db") "push:device" (jid "nocolon");
  Kv.set (d_db "/data/app.db") "push:session:ghost" (jn "0");
  Kv.set (d_db "/data/app.db") "push:session:" (jn "9");
  Kv.set (d_db "/data/app.db") "other:key" (jn "1");
  Kv.log := [];
  persist_push st;
  kv_dump "S33.4";
  push_dump "S33.4" st;
  persist_push st;
  kv_dump "S33.5";
  let st2 = d_state () in
  Hashtbl.replace st2.push_devices "junk" (mk_device "junk" "J" "ios");
  Hashtbl.replace st2.push_session_bells "junk" (jn "0");
  st2.push_settings <- jo [ ("keep", Json.Bool true) ];
  load_push st2 (d_db "/data/app.db");
  push_dump "S33.6" st2;
  Kv.store := [];
  Kv.set (d_db "/data/app.db") "push:device:bad1" (jo [ ("id", js "bad1") ]);
  Kv.set (d_db "/data/app.db") "push:device:bad2"
    (jo [ ("id", js "bad2"); ("name", js "N") ]);
  Kv.set (d_db "/data/app.db") "push:device:min"
    (jo
       [
         ("id", js "min"); ("name", js "Min"); ("platform", js "web");
       ]);
  Kv.set (d_db "/data/app.db") "push:device:full"
    (jo
       [
         ("id", js "full"); ("name", js "Full"); ("platform", js "ios");
         ("callbackURL", js "cb"); ("phoneKey", js "pk");
         ("serverKey", js "sk"); ("secret", js "sh");
         ("expiresAt", jn "1.5");
         ("settings", jo [ ("other", js "z") ]);
         ("paused", js "yes");
         ("sessions", jo [ ("a", jn "1"); ("a", jn "2") ]);
         ("createdAt", js "x"); ("updatedAt", jn "9007199254740993");
       ]);
  Kv.set (d_db "/data/app.db") "push:device:odd"
    (jo
       [
         ("id", js "odd"); ("name", js "Odd"); ("platform", js "ios");
         ("settings", js "raw"); ("sessions", Json.Array [ jn "1" ]);
         ("paused", Json.Bool true); ("expiresAt", jn "1e3");
       ]);
  Kv.set (d_db "/data/app.db") "push:session:s9" (jo [ ("x", jn "1") ]);
  Kv.set (d_db "/data/app.db") "push:session:" (jn "5");
  Kv.log := [];
  let st3 = d_state () in
  load_push st3 (d_db "/data/app.db");
  kv_dump "S33.7";
  push_dump "S33.7" st3;
  Kv.set (d_db "/data/app.db") "push:settings" (jn "42");
  load_push st3 (d_db "/data/app.db");
  push_dump "S33.8" st3;
  Kv.set (d_db "/data/app.db") "push:settings"
    (jo [ ("a", jn "1"); ("a", jn "2") ]);
  Kv.log := [];
  d_set_db st3 "/data/app.db";
  load_push st3 (d_db "/data/app.db");
  push_dump "S33.9" st3;
  persist_push st3;
  kv_dump "S33.9"

let s34 () =
  d_fresh ();
  let st = d_state () in
  Sqlite_store.query_rows :=
    [
      [
        Some "a1"; Some "p1"; None; Some "/d1"; Some "web"; Some "T";
        Some "e"; Some "u"; None; None; None; None; Some "11"; Some "22";
      ];
      auto_row "au1" "p1" None "/d1" "Nightly" None "UTC" None "active"
        None None "0" None None None None None None None None None "111"
        "222";
      [
        Some "sec1"; Some "API_KEY"; Some "global"; None; Some "v1";
        Some "100"; Some "200";
      ];
    ];
  Sqlite_store.cred_entries :=
    [
      {
        Credential.id = "c1";
        integration_id = "int1";
        label = "main";
        active = true;
        value = cred_key None;
      };
    ];
  Kv.set (d_db "/data/app.db") "push:settings"
    (jo [ ("paused", Json.Bool true) ]);
  Kv.set (d_db "/data/app.db") "push:device:dev1"
    (push_device_stored_json (mk_device "dev1" "Phone" "ios"));
  Kv.set (d_db "/data/app.db") "push:session:s1" (jn "1");
  Kv.log := [];
  load_persisted st (d_db "/data/app.db");
  query_dump "S34.1";
  cred_dump "S34.1";
  kv_dump "S34.1";
  cols_dump "S34.1" st;
  push_dump "S34.1" st;
  Sqlite_store.query_error := Some (Sqlite_store.Sqlite_error "qfail");
  line
    ("S34.2 "
    ^ exn_str (fun () ->
          load_persisted st (d_db "/data/app.db");
          "ok"));
  query_dump "S34.2";
  cols_dump "S34.2" st;
  Sqlite_store.query_error := None;
  Sqlite_store.cred_error := Some (Sqlite_store.Decode_error "bad cred");
  line
    ("S34.3 "
    ^ exn_str (fun () ->
          load_persisted st (d_db "/data/app.db");
          "ok"));
  cred_dump "S34.3";
  cols_dump "S34.3" st;
  Sqlite_store.cred_error := None;
  load_persisted_hook := load_persisted;
  let st2 = d_state () in
  attach_db st2 (d_db "/data/app.db");
  line
    (Printf.sprintf "S34.4 media_calls=%d media_db=%d db=%d"
       Server_media.default_state.attach_calls
       Server_media.default_state.last_db
       (match st2.db with Some db -> db.Sqlite_store.token | None -> -1));
  cols_dump "S34.4" st2;
  push_dump "S34.4" st2;
  Sqlite_store.query_error := Some (Sqlite_store.Not_found "gone");
  let st3 = d_state () in
  line
    ("S34.5 "
    ^ exn_str (fun () ->
          attach_db st3 (d_db "/data/app.db");
          "ok"));
  line
    (Printf.sprintf "S34.5 media_calls=%d db=%d"
       Server_media.default_state.attach_calls
       (match st3.db with Some db -> db.Sqlite_store.token | None -> -1));
  Sqlite_store.query_error := None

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
  s20 ();
  s21 ();
  s22 ();
  s23 ();
  s24 ();
  s25 ();
  s26 ();
  s27 ();
  s28 ();
  s29 ();
  s30 ();
  s31 ();
  s32 ();
  s33 ();
  s34 ()
