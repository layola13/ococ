(* Oracle for the browser_connection differential. Runs the
   original lib/browser_connection.ml (extracted verbatim
   from git e5af7620 by the runner) with the real json.ml.
   Host callbacks are scripted to mirror the SLA crate's
   injected scripts: publish logs control events (requestID
   normalized to REQ) and can raise / submit / cancel /
   detach / move / dispose / preempt from inside the command
   publish; grant can fail, raise, or run a one-shot hook
   (detach / preempt via a thread / delete / move / dispose /
   observe / tunnel) inside the grant; revoke logs and can
   raise. Tunnels use real loopback sockets. SIGPIPE is
   ignored so EPIPE surfaces as Unix_error, as in the app. *)

let () = Sys.set_signal Sys.sigpipe Sys.Signal_ignore

module BC = Browser_connection

let line name value = Printf.printf "%s=%s\n%!" name value
let bstr b = if b then "true" else "false"
let opt = function None -> "-" | Some s -> s
let err_s (e : BC.error) = e.code ^ ":" ^ e.message
let unit_s = function Ok () -> "ok" | Error e -> "err:" ^ err_s e
let res_s = function
  | Ok v -> "ok:" ^ Json.to_string v
  | Error e -> "err:" ^ err_s e

let status_s t session_id =
  match BC.status_of t ~session_id with
  | None -> "none"
  | Some BC.Attaching -> "attaching"
  | Some BC.Attached -> "attached"
  | Some BC.Revoking -> "revoking"

let join_log = function [] -> "-" | xs -> String.concat ";" xs

type cfg = {
  mutable publish_mode : int;
  mutable outcome : Json.t;
  mutable fail_next : int;
  mutable fail_type : string;
  mutable grant_result : bool;
  mutable grant_raises : bool;
  mutable grant_hook : int;
  mutable hook_conn : string;
  mutable revoke_raises : bool;
  mutable validate_state_mode : int;
  mutable validate_action_mode : int;
  mutable observed : string;
  mutable io_observed : string;
  mutable tunnel_port : int;
  publish_log : string list ref;
  grant_log : string list ref;
  revoke_log : string list ref;
  reg : BC.t option ref;
  preempt_result : (BC.handle, BC.error) result option ref;
  preempt_thread : Thread.t option ref;
  action_thread : Thread.t option ref;
}

let new_cfg () =
  {
    publish_mode = 0;
    outcome = Json.Null;
    fail_next = 0;
    fail_type = "";
    grant_result = true;
    grant_raises = false;
    grant_hook = 0;
    hook_conn = "";
    revoke_raises = false;
    validate_state_mode = 0;
    validate_action_mode = 0;
    observed = "";
    io_observed = "";
    tunnel_port = 9;
    publish_log = ref [];
    grant_log = ref [];
    revoke_log = ref [];
    reg = ref None;
    preempt_result = ref None;
    preempt_thread = ref None;
    action_thread = ref None;
  }

let normalize_control control =
  match control with
  | Json.Object fields ->
      Json.Object
        (List.map
           (fun (k, v) -> if k = "requestID" then (k, Json.String "REQ") else (k, v))
           fields)
  | other -> other

let control_field name control =
  match BC.json_string_field name control with Some s -> s | None -> ""

let publish_action cfg session_id control =
  let mode = cfg.publish_mode in
  cfg.publish_mode <- 0;
  match !(cfg.reg) with
  | None -> ()
  | Some t ->
      let conn = control_field "connectionID" control in
      let req = control_field "requestID" control in
      (match mode with
      | 1 ->
          ignore
            (BC.submit_result t ~session_id ~connection_id:conn ~request_id:req
               cfg.outcome);
          raise (Failure "publish boom")
      | 2 ->
          cfg.io_observed <-
            bstr
              (BC.submit_result t ~session_id ~connection_id:conn
                 ~request_id:req cfg.outcome)
      | 3 ->
          (* cancel from another thread while request waits;
             inside the publish callback it would collide
             with the publish mutex *)
          cfg.action_thread :=
            Some
              (Thread.create
                 (fun () ->
                   Thread.delay 0.02;
                   cfg.io_observed <-
                     bstr (BC.cancel_request t ~session_id ~request_id:req))
                 ())
      | 4 -> ignore (BC.detach t ~session_id ~connection_id:conn)
      | 5 -> BC.session_moved t ~session_id
      | 6 -> BC.dispose t
      | 7 ->
          cfg.action_thread :=
            Some
              (Thread.create
                 (fun () ->
                   Thread.delay 0.02;
                   ignore
                     (BC.attach t ~session_id
                        ~connection_id:cfg.hook_conn ~version:4))
                 ())
      | 8 ->
          cfg.io_observed <-
            (match
               BC.pull_command t ~session_id ~connection_id:conn
                 ~request_id:req
             with
            | Some cmd -> Json.to_string cmd
            | None -> "-");
          ignore
            (BC.submit_result t ~session_id ~connection_id:conn ~request_id:req
               cfg.outcome)
      | 9 ->
          let a =
            BC.submit_result t ~session_id ~connection_id:"wrong"
              ~request_id:req cfg.outcome
          in
          let b =
            BC.submit_result t ~session_id ~connection_id:conn
              ~request_id:"unknown-req" cfg.outcome
          in
          cfg.io_observed <- bstr a ^ "/" ^ bstr b
      | _ -> ())

let grant_hook cfg session_id connection_id =
  let hook = cfg.grant_hook in
  cfg.grant_hook <- 0;
  match !(cfg.reg) with
  | None -> ()
  | Some t -> (
      match hook with
      | 1 -> ignore (BC.detach t ~session_id ~connection_id)
      | 2 ->
          let th =
            Thread.create
              (fun () ->
                cfg.preempt_result :=
                  Some
                    (BC.attach t ~session_id
                       ~connection_id:cfg.hook_conn ~version:4))
              ()
          in
          cfg.preempt_thread := Some th;
          (* let the preempting attach register (its grant
             then blocks on the sync mutex we hold) *)
          Thread.delay 0.3
      | 3 -> BC.session_deleted t ~session_id
      | 4 -> BC.session_moved t ~session_id
      | 5 -> BC.dispose t
      | 7 ->
          let sel =
            match BC.select_connection t ~session_id with
            | Ok _ -> "ok"
            | Error e -> e.code
          in
          let pub =
            match
              BC.publish_state t ~session_id ~connection_id
                BC.empty_browser_state
            with
            | Ok () -> "ok"
            | Error e -> e.message
          in
          let req =
            match
              BC.request t ~session_id
                ~action_json:
                  (Json.Object [ ("type", Json.String "click") ])
                ~timeout_ms:40 ()
            with
            | Ok _ -> "ok"
            | Error e -> e.code
          in
          cfg.observed <-
            (let seq1_0 = (status_s t session_id) in let seq1_1 = (sel) in let seq1_2 = (pub) in let seq1_3 = (req) in String.concat "|" [seq1_0; seq1_1; seq1_2; seq1_3])
      | 8 -> (
          match
            BC.tunnel_open t ~session_id ~connection_id ~host:"127.0.0.1"
              ~port:cfg.tunnel_port
          with
          | Ok tunnel_id ->
              cfg.observed <-
                (match BC.tunnel_close t ~session_id ~connection_id ~tunnel_id with
                | Ok () -> "ok/closed"
                | Error _ -> "ok")
          | Error e -> cfg.observed <- e.message)
      | _ -> ())

let make_reg cfg =
  let validate_state =
    match cfg.validate_state_mode with
    | 1 -> Some (fun _ -> true)
    | 2 -> Some (fun _ -> false)
    | _ -> None
  in
  let validate_action =
    match cfg.validate_action_mode with
    | 1 -> Some (fun _ -> true)
    | 2 -> Some (fun _ -> false)
    | _ -> None
  in
  let t =
    BC.make
      ~publish:(fun ~session_id control ->
        cfg.publish_log :=
          !(cfg.publish_log)
          @ [ session_id ^ "|" ^ Json.to_string (normalize_control control) ];
        let ctype = control_field "type" control in
        if cfg.fail_next > 0 && (cfg.fail_type = "" || cfg.fail_type = ctype)
        then begin
          cfg.fail_next <- cfg.fail_next - 1;
          raise (Failure "publish boom")
        end;
        if ctype = "command" && cfg.publish_mode <> 0 then
          publish_action cfg session_id control)
      ?validate_state ?validate_action
      ~grant:(fun ~session_id ~connection_id ->
        cfg.grant_log :=
          !(cfg.grant_log) @ [ session_id ^ "|" ^ connection_id ];
        grant_hook cfg session_id connection_id;
        if cfg.grant_raises then raise (Failure "grant boom");
        cfg.grant_result)
      ~revoke:(fun ~session_id ~connection_id ->
        cfg.revoke_log :=
          !(cfg.revoke_log) @ [ session_id ^ "|" ^ connection_id ];
        if cfg.revoke_raises then raise (Failure "revoke boom"))
      ()
  in
  cfg.reg := Some t;
  t

let attach_s = function
  | Ok h -> "ok:" ^ string_of_int (BC.handle_attempt h)
  | Error e -> "err:" ^ err_s e

let wait_s h =
  match BC.wait_attach h with `Closed -> "closed" | `Replaced -> "replaced"

let action ty = Json.Object [ ("type", Json.String ty) ]

let outcome_success result =
  Json.Object [ ("type", Json.String "success"); ("result", result) ]

let tab id url =
  Json.Object [ ("id", Json.String id); ("url", Json.String url) ]

let state tabs focused =
  Json.Object
    [
      ("tabs", Json.Array tabs);
      ( "focusedTabID",
        match focused with None -> Json.Null | Some f -> Json.String f );
    ]

let tab_ids tabs =
  String.concat ","
    (List.map
       (fun t -> opt (BC.json_string_field "id" t))
       tabs)

(* loopback helpers *)
let listener () =
  let ls = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt ls Unix.SO_REUSEADDR true;
  Unix.bind ls (Unix.ADDR_INET (Unix.inet_addr_of_string "127.0.0.1", 0));
  Unix.listen ls 128;
  let port =
    match Unix.getsockname ls with Unix.ADDR_INET (_, p) -> p | _ -> 0
  in
  (ls, port)

let closed_port () =
  let ls, port = listener () in
  Unix.close ls;
  port

let accept_peer ls =
  let peer, _ = Unix.accept ls in
  peer

let send_str fd s =
  let b = Bytes.of_string s in
  let rec loop off =
    if off < Bytes.length b then
      loop (off + Unix.write fd b off (Bytes.length b - off))
  in
  loop 0

let recv_exact fd n =
  let buf = Bytes.create n in
  let rec loop off =
    if off >= n then Bytes.to_string buf
    else
      match Unix.select [ fd ] [] [] 2.0 with
      | [], _, _ -> Bytes.sub_string buf 0 off ^ "<timeout>"
      | _ ->
          let got = Unix.read fd buf off (n - off) in
          if got = 0 then Bytes.sub_string buf 0 off ^ "<eof>"
          else loop (off + got)
  in
  loop 0

let recv_eof fd =
  match Unix.select [ fd ] [] [] 2.0 with
  | [], _, _ -> false
  | _ ->
      let buf = Bytes.create 16 in
      (try Unix.read fd buf 0 16 = 0 with Unix.Unix_error _ -> true)

let rst_peer ls =
  let peer = accept_peer ls in
  Unix.setsockopt_optint peer Unix.SO_LINGER (Some 0);
  Unix.close peer;
  Thread.delay 0.2

let pure () =
  line "browser_connection.constants"
    (Printf.sprintf "%d/%d/%d/%d" BC.protocol_version BC.request_timeout_ms
       BC.max_tunnels BC.tunnel_chunk_bytes);
  line "browser_connection.constants2"
    (Printf.sprintf "%d/%d" BC.permission_sync_timeout_ms
       (int_of_float BC.tunnel_connect_timeout_s));
  line "browser_connection.errors"
    (err_s BC.not_attached_error
    ^ "|" ^ err_s (BC.dispatch_failed_error "click")
    ^ "|" ^ err_s (BC.timed_out_error "click" 5000));
  line "browser_connection.errors2"
    ((let seq2_0 = (err_s BC.still_connecting_error) in let seq2_1 = (err_s BC.disconnected_before_dispatch_error) in let seq2_2 = (err_s BC.disconnected_after_dispatch_error) in let seq2_3 = (err_s (BC.unavailable "x")) in String.concat "|" [seq2_0; seq2_1; seq2_2; seq2_3]));
  line "browser_connection.timed_out_g"
    (String.concat "|"
       (List.map
          (fun ms -> (BC.timed_out_error "a" ms).message)
          [ 1500; 50; 1234567; 9999999; 0; -1500; 40 ]));
  line "browser_connection.base64"
    (BC.base64_encode "hello?" ^ "/"
    ^ opt (BC.base64_decode "aGVsbG8/")
    ^ "/" ^ opt (BC.base64_decode "!!!"));
  line "browser_connection.base64_more"
    (String.concat "/"
       [
         BC.base64_encode "";
         BC.base64_encode "f";
         BC.base64_encode "fo";
         BC.base64_encode "foo";
         BC.base64_encode "foob";
         BC.base64_encode "\x00\xff\xfe";
         opt (BC.base64_decode "Zg==");
         opt (BC.base64_decode "Zm8=");
         opt (BC.base64_decode "Zm9v");
         opt (BC.base64_decode " Z g = =\n");
         opt (BC.base64_decode "");
       ]);
  line "browser_connection.base64_bad"
    (String.concat "/"
       (List.map
          (fun s -> opt (BC.base64_decode s))
          [ "Zg="; "Z==="; "===="; "Zm9vYg"; "Zg==Zg=="; "Zm$v"; "Zg=a" ]));
  line "browser_connection.json_string_field"
    (opt
       (BC.json_string_field "name"
          (Json.Object [ ("name", Json.String "tab") ])));
  line "browser_connection.json_string_field_more"
    (String.concat "/"
       [
         opt (BC.json_string_field "name" (Json.Object []));
         opt
           (BC.json_string_field "name"
              (Json.Object [ ("name", Json.Number "3") ]));
         opt (BC.json_string_field "name" (Json.Array []));
         opt
           (BC.json_string_field "name"
              (Json.Object
                 [ ("name", Json.String "first"); ("name", Json.String "second") ]));
       ]);
  let u = BC.uuid () in
  line "browser_connection.uuid_shape"
    (Printf.sprintf "%d/%c/%c/%c/%c" (String.length u) u.[8] u.[13] u.[14]
       u.[18]
    ^ "/"
    ^ bstr (List.mem u.[19] [ '8'; '9'; 'a'; 'b' ]));
  line "browser_connection.valid_host"
    (String.concat ""
       (List.map
          (fun h -> if BC.valid_tunnel_host h then "1" else "0")
          [
            "example.com";
            "a_b-c.d:80";
            "%eth0";
            "";
            String.make 253 'a';
            String.make 254 'a';
            "bad host";
            "bad/host";
            "-";
            ".";
            "host_name";
          ]));
  line "browser_connection.validators"
    (String.concat ""
       (List.map
          (fun j -> if BC.default_validate_state j then "1" else "0")
          [
            state [] None;
            state [ tab "t" "u" ] (Some "t");
            Json.Object [ ("tabs", Json.Array []) ];
            Json.Object
              [ ("tabs", Json.Object []); ("focusedTabID", Json.Null) ];
            Json.Object
              [ ("tabs", Json.Array []); ("focusedTabID", Json.Number "1") ];
            Json.Array [];
          ])
    ^ "/"
    ^ String.concat ""
        (List.map
           (fun j -> if BC.default_validate_action j then "1" else "0")
           [
             action "click";
             Json.Object [];
             Json.Object [ ("type", Json.Number "1") ];
             Json.String "click";
           ]));
  line "browser_connection.control"
    ((let seq3_0 = (Json.to_string BC.empty_browser_state) in let seq3_1 = (Json.to_string (BC.control_attached "c1")) in let seq3_2 = (Json.to_string (BC.control_command "c1" "r1")) in let seq3_3 = (Json.to_string (BC.control_cancel "c1" "r1")) in String.concat "|" [seq3_0; seq3_1; seq3_2; seq3_3]));
  line "browser_connection.build_command"
    ((let seq4_0 = (Json.to_string
           (BC.build_command ~action_json:(action "click") ~generation:None
              ~files:(Json.Array []) ~inspect:false ~target:None)) in let seq4_1 = (Json.to_string
           (BC.build_command ~action_json:(action "click") ~generation:(Some 7)
              ~files:(Json.Array [ Json.String "f" ]) ~inspect:true
              ~target:(Some (tab "t1" "u1")))) in String.concat "|" [seq4_0; seq4_1]));
  line "browser_connection.tab_unavailable"
    ((let seq5_0 = (err_s (BC.tab_unavailable_error "tx" [])) in let seq5_1 = (err_s
           (BC.tab_unavailable_error "tx" [ tab "t1" "u1"; tab "t2" "u2" ])) in String.concat "|" [seq5_0; seq5_1]));
  let many =
    List.init 12 (fun i ->
        tab (Printf.sprintf "t%d" i) (Printf.sprintf "u%d" i))
  in
  line "browser_connection.tab_unavailable_more"
    (err_s (BC.tab_unavailable_error "tx" many));
  line "browser_connection.tab_unavailable_long"
    (err_s
       (BC.tab_unavailable_error "tx"
          [
            tab "t1" (String.make 101 'u');
            Json.Object [ ("id", Json.String "t2") ];
            Json.Object [ ("url", Json.String "u3") ];
          ]))

let attach_cases () =
  (* bad version *)
  let cfg = new_cfg () in
  let t = make_reg cfg in
  line "bc.attach_bad_version"
    (attach_s (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:3)
    ^ "|" ^ status_s t "s1" ^ "|" ^ join_log !(cfg.publish_log));
  (* attach ok + inventory defaults *)
  let cfg = new_cfg () in
  let t = make_reg cfg in
  let h =
    match BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4 with
    | Ok h -> h
    | Error e -> failwith (err_s e)
  in
  line "bc.attach_ok"
    ((let seq6_0 = (string_of_int (BC.handle_attempt h)) in let seq6_1 = (BC.handle_session_id h) in let seq6_2 = (BC.handle_connection_id h) in let seq6_3 = (status_s t "s1") in let seq6_4 = (bstr (BC.is_attached t ~session_id:"s1")) in let seq6_5 = (tab_ids (BC.tabs_of t ~session_id:"s1")) in let seq6_6 = (opt (BC.focused t ~session_id:"s1")) in let seq6_7 = ((match BC.state_of t ~session_id:"s1" with
         | Some s -> Json.to_string s
         | None -> "-")) in let seq6_8 = (join_log !(cfg.publish_log)) in let seq6_9 = (join_log !(cfg.grant_log)) in let seq6_10 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq6_0; seq6_1; seq6_2; seq6_3; seq6_4; seq6_5; seq6_6; seq6_7; seq6_8; seq6_9; seq6_10]));
  (* publish state + select *)
  let st = state [ tab "t1" "u1"; tab "t2" "u2" ] (Some "t2") in
  line "bc.publish_state"
    ((let seq7_0 = (unit_s (BC.publish_state t ~session_id:"s1" ~connection_id:"c1" st)) in let seq7_1 = (tab_ids (BC.tabs_of t ~session_id:"s1")) in let seq7_2 = (opt (BC.focused t ~session_id:"s1")) in let seq7_3 = (unit_s
           (BC.publish_state t ~session_id:"s1" ~connection_id:"wrong" st)) in let seq7_4 = (unit_s
           (BC.publish_state t ~session_id:"s1" ~connection_id:"c1"
              (Json.Object [ ("tabs", Json.Array []) ]))) in let seq7_5 = (unit_s
           (BC.publish_state t ~session_id:"nope" ~connection_id:"c1" st)) in let seq7_6 = ((match BC.select_connection t ~session_id:"s1" with
         | Ok (conn, tabs) -> conn ^ ":" ^ tab_ids tabs
         | Error e -> "err:" ^ e.code)) in let seq7_7 = ((match BC.select_connection t ~session_id:"nope" with
         | Ok _ -> "ok"
         | Error e -> "err:" ^ e.code)) in String.concat "|" [seq7_0; seq7_1; seq7_2; seq7_3; seq7_4; seq7_5; seq7_6; seq7_7]));
  line "bc.select_target"
    ((let seq8_0 = ((match
            BC.select_target t ~session_id:"s1" ~action_json:(action "click")
          with
         | Ok (conn, None) -> conn ^ ":none"
         | Ok (_, Some _) -> "some"
         | Error e -> "err:" ^ e.code)) in let seq8_1 = ((match
            BC.select_target t ~session_id:"s1"
              ~action_json:
                (Json.Object
                   [ ("type", Json.String "click"); ("tabID", Json.String "t2") ])
          with
         | Ok (conn, Some tab) -> conn ^ ":" ^ Json.to_string tab
         | Ok (_, None) -> "none"
         | Error e -> "err:" ^ e.code)) in let seq8_2 = ((match
            BC.select_target t ~session_id:"s1"
              ~action_json:
                (Json.Object
                   [ ("type", Json.String "click"); ("tabID", Json.String "tx") ])
          with
         | Ok _ -> "ok"
         | Error e -> "err:" ^ err_s e)) in let seq8_3 = ((match
            BC.select_target t ~session_id:"s1"
              ~action_json:
                (Json.Object
                   [ ("type", Json.String "click"); ("tabID", Json.Number "2") ])
          with
         | Ok (conn, None) -> conn ^ ":none"
         | Ok (_, Some _) -> "some"
         | Error e -> "err:" ^ e.code)) in String.concat "|" [seq8_0; seq8_1; seq8_2; seq8_3]));
  (* detach *)
  line "bc.detach"
    ((let seq9_0 = (bstr (BC.detach t ~session_id:"s1" ~connection_id:"wrong")) in let seq9_1 = (status_s t "s1") in let seq9_2 = (bstr (BC.detach t ~session_id:"s1" ~connection_id:"c1")) in let seq9_3 = (status_s t "s1") in let seq9_4 = (wait_s h) in let seq9_5 = (bstr (BC.detach t ~session_id:"s1" ~connection_id:"c1")) in let seq9_6 = (join_log !(cfg.revoke_log)) in let seq9_7 = (unit_s (BC.publish_state t ~session_id:"s1" ~connection_id:"c1" st) ^ "|" ^ bstr (BC.close_attachment t ~session_id:"s1" ~connection_id:"c1")) in String.concat "|" [seq9_0; seq9_1; seq9_2; seq9_3; seq9_4; seq9_5; seq9_6; seq9_7]));
  (* preempt *)
  let cfg = new_cfg () in
  let t = make_reg cfg in
  let h1 =
    match BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4 with
    | Ok h -> h
    | Error e -> failwith (err_s e)
  in
  ignore (BC.publish_state t ~session_id:"s1" ~connection_id:"c1" st);
  let h2 = BC.attach t ~session_id:"s1" ~connection_id:"c2" ~version:4 in
  line "bc.preempt"
    ((let seq10_0 = (attach_s h2) in let seq10_1 = (wait_s h1) in let seq10_2 = (status_s t "s1") in let seq10_3 = (tab_ids (BC.tabs_of t ~session_id:"s1")) in let seq10_4 = (join_log !(cfg.publish_log)) in let seq10_5 = (join_log !(cfg.grant_log)) in let seq10_6 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq10_0; seq10_1; seq10_2; seq10_3; seq10_4; seq10_5; seq10_6]));
  (* grant fail / raises *)
  let cfg = new_cfg () in
  cfg.grant_result <- false;
  let t = make_reg cfg in
  line "bc.grant_fail"
    ((let seq11_0 = (attach_s (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4)) in let seq11_1 = (status_s t "s1") in let seq11_2 = (join_log !(cfg.publish_log)) in let seq11_3 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq11_0; seq11_1; seq11_2; seq11_3]));
  let cfg = new_cfg () in
  cfg.grant_raises <- true;
  let t = make_reg cfg in
  line "bc.grant_raises"
    ((let seq12_0 = (attach_s (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4)) in let seq12_1 = (status_s t "s1") in let seq12_2 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq12_0; seq12_1; seq12_2]));
  (* grant hooks *)
  let hook_case ?(closed = true) name hook =
    let cfg = new_cfg () in
    cfg.grant_hook <- hook;
    cfg.hook_conn <- "c2";
    let t = make_reg cfg in
    let r = BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4 in
    let deferred =
      match !(cfg.preempt_thread) with
      | Some th ->
          Thread.join th;
          (match !(cfg.preempt_result) with
          | Some r -> attach_s r
          | None -> "-")
      | None -> "-"
    in
    let wait =
      match r with Ok h when closed -> wait_s h | _ -> "-"
    in
    line name
      ((let seq13_0 = (attach_s r) in let seq13_1 = (wait) in let seq13_2 = (deferred) in let seq13_3 = (status_s t "s1") in let seq13_4 = (join_log !(cfg.publish_log)) in let seq13_5 = (join_log !(cfg.revoke_log)) in let seq13_6 = (cfg.observed) in String.concat "|" [seq13_0; seq13_1; seq13_2; seq13_3; seq13_4; seq13_5; seq13_6]));
    (cfg, t)
  in
  ignore (hook_case "bc.grant_hook_detach" 1);
  ignore (hook_case "bc.grant_hook_deleted" 3);
  ignore (hook_case "bc.grant_hook_moved" 4);
  let cfg, t = hook_case "bc.grant_hook_dispose" 5 in
  line "bc.after_dispose"
    ((let seq14_0 = (attach_s (BC.attach t ~session_id:"s2" ~connection_id:"c9" ~version:4)) in let seq14_1 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq14_0; seq14_1]));
  BC.dispose t;
  line "bc.dispose_again" (join_log !(cfg.revoke_log));
  ignore (hook_case "bc.grant_hook_preempt" 2);
  ignore (hook_case ~closed:false "bc.grant_hook_observe" 7);
  (* session deleted / moved while attached *)
  let cfg = new_cfg () in
  let t = make_reg cfg in
  let h =
    match BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4 with
    | Ok h -> h
    | Error e -> failwith (err_s e)
  in
  BC.session_deleted t ~session_id:"s1";
  BC.session_deleted t ~session_id:"nope";
  line "bc.session_deleted"
    ((let seq15_0 = (status_s t "s1") in let seq15_1 = (wait_s h) in let seq15_2 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq15_0; seq15_1; seq15_2]));
  let cfg = new_cfg () in
  let t = make_reg cfg in
  let h =
    match BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4 with
    | Ok h -> h
    | Error e -> failwith (err_s e)
  in
  BC.session_moved t ~session_id:"s1";
  BC.session_moved t ~session_id:"nope";
  line "bc.session_moved"
    ((let seq16_0 = (status_s t "s1") in let seq16_1 = (wait_s h) in let seq16_2 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq16_0; seq16_1; seq16_2]));
  (* dispose two sessions *)
  let cfg = new_cfg () in
  let t = make_reg cfg in
  let h1 =
    match BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4 with
    | Ok h -> h
    | Error e -> failwith (err_s e)
  in
  let h2 =
    match BC.attach t ~session_id:"s2" ~connection_id:"c2" ~version:4 with
    | Ok h -> h
    | Error e -> failwith (err_s e)
  in
  BC.dispose t;
  line "bc.dispose_two"
    ((let seq17_0 = (wait_s h1) in let seq17_1 = (wait_s h2) in let seq17_2 = (status_s t "s1") in let seq17_3 = (String.concat ";" (List.sort String.compare !(cfg.revoke_log))) in let seq17_4 = (attach_s (BC.attach t ~session_id:"s3" ~connection_id:"c3" ~version:4)) in String.concat "|" [seq17_0; seq17_1; seq17_2; seq17_3; seq17_4]));
  (* publish attached raises *)
  let cfg = new_cfg () in
  cfg.fail_next <- 1;
  cfg.fail_type <- "attached";
  let t = make_reg cfg in
  line "bc.publish_attached_raises"
    ((let seq18_0 = (attach_s (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4)) in let seq18_1 = (status_s t "s1") in let seq18_2 = (join_log !(cfg.publish_log)) in String.concat "|" [seq18_0; seq18_1; seq18_2]));
  (* revoke raises is swallowed *)
  let cfg = new_cfg () in
  cfg.revoke_raises <- true;
  let t = make_reg cfg in
  ignore (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4);
  line "bc.revoke_raises"
    ((let seq19_0 = (bstr (BC.detach t ~session_id:"s1" ~connection_id:"c1")) in let seq19_1 = (status_s t "s1") in let seq19_2 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq19_0; seq19_1; seq19_2]));
  (* custom validators *)
  let cfg = new_cfg () in
  cfg.validate_state_mode <- 1;
  let t = make_reg cfg in
  ignore (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4);
  line "bc.validate_state_always"
    ((let seq20_0 = (unit_s
           (BC.publish_state t ~session_id:"s1" ~connection_id:"c1"
              (Json.String "garbage"))) in let seq20_1 = (tab_ids (BC.tabs_of t ~session_id:"s1")) in let seq20_2 = (opt (BC.focused t ~session_id:"s1")) in String.concat "|" [seq20_0; seq20_1; seq20_2]));
  let cfg = new_cfg () in
  cfg.validate_state_mode <- 2;
  cfg.validate_action_mode <- 2;
  let t = make_reg cfg in
  ignore (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4);
  line "bc.validate_never"
    ((let seq21_0 = (unit_s (BC.publish_state t ~session_id:"s1" ~connection_id:"c1" st)) in let seq21_1 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(action "click")
              ~timeout_ms:40 ())) in String.concat "|" [seq21_0; seq21_1]));
  let cfg = new_cfg () in
  cfg.validate_action_mode <- 1;
  cfg.fail_next <- 1;
  cfg.fail_type <- "command";
  let t = make_reg cfg in
  ignore (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4);
  line "bc.validate_action_always"
    (res_s
       (BC.request t ~session_id:"s1" ~action_json:(Json.Object [])
          ~timeout_ms:40 ()))

let join_action cfg =
  match !(cfg.action_thread) with
  | Some th ->
      Thread.join th;
      cfg.action_thread := None
  | None -> ()

let attached_reg () =
  let cfg = new_cfg () in
  let t = make_reg cfg in
  ignore (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4);
  (cfg, t)

let request_cases () =
  (* success *)
  let cfg, t = attached_reg () in
  cfg.publish_mode <- 2;
  cfg.outcome <-
    outcome_success
      (Json.Object [ ("ok", Json.Bool true); ("n", Json.Number "1") ]);
  line "bc.request_success"
    ((let seq22_0 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(action "click")
              ~timeout_ms:2000 ())) in let seq22_1 = (cfg.io_observed) in let seq22_2 = (join_log !(cfg.publish_log)) in let seq22_3 = (bstr
           (BC.submit_result t ~session_id:"s1" ~connection_id:"c1"
              ~request_id:"REQ" cfg.outcome)) in let seq22_4 = ((match
            BC.pull_command t ~session_id:"s1" ~connection_id:"c1"
              ~request_id:"REQ"
          with
         | Some _ -> "some"
         | None -> "none")) in String.concat "|" [seq22_0; seq22_1; seq22_2; seq22_3; seq22_4]));
  (* failure outcome *)
  let cfg, t = attached_reg () in
  cfg.publish_mode <- 2;
  cfg.outcome <-
    Json.Object
      [
        ("type", Json.String "failure");
        ("code", Json.String "no_tab");
        ("message", Json.String "tab gone");
      ];
  line "bc.request_failure"
    (res_s
       (BC.request t ~session_id:"s1" ~action_json:(action "click")
          ~timeout_ms:2000 ()));
  (* malformed outcomes then timeout *)
  let malformed name outcome =
    let cfg, t = attached_reg () in
    cfg.publish_mode <- 2;
    cfg.outcome <- outcome;
    line name
      ((let seq23_0 = (res_s
             (BC.request t ~session_id:"s1" ~action_json:(action "click")
                ~timeout_ms:40 ())) in let seq23_1 = (cfg.io_observed) in let seq23_2 = (join_log !(cfg.publish_log)) in String.concat "|" [seq23_0; seq23_1; seq23_2]))
  in
  malformed "bc.request_malformed_success"
    (Json.Object [ ("type", Json.String "success") ]);
  malformed "bc.request_malformed_failure"
    (Json.Object
       [ ("type", Json.String "failure"); ("code", Json.String "x") ]);
  malformed "bc.request_malformed_type"
    (Json.Object [ ("type", Json.String "weird") ]);
  malformed "bc.request_malformed_nonobject" (Json.String "nope");
  (* invalid action / no attachment / pinned *)
  let cfg, t = attached_reg () in
  line "bc.request_invalid"
    ((let seq24_0 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(Json.Object [])
              ~timeout_ms:40 ())) in let seq24_1 = (join_log !(cfg.publish_log)) in String.concat "|" [seq24_0; seq24_1]));
  let cfg = new_cfg () in
  let t = make_reg cfg in
  line "bc.request_unattached"
    (res_s
       (BC.request t ~session_id:"s1" ~action_json:(action "click")
          ~timeout_ms:40 ()));
  let cfg, t = attached_reg () in
  cfg.publish_mode <- 2;
  cfg.outcome <- outcome_success (Json.String "pinned-ok");
  line "bc.request_pinned"
    ((let seq25_0 = (res_s
           (BC.request t ~session_id:"s1" ~connection_id:"wrong"
              ~action_json:(action "click") ~timeout_ms:40 ())) in let seq25_1 = (res_s
           (BC.request t ~session_id:"s1" ~connection_id:"c1"
              ~action_json:(action "click") ~timeout_ms:2000 ())) in String.concat "|" [seq25_0; seq25_1]));
  (* dispatch failed *)
  let cfg, t = attached_reg () in
  cfg.fail_next <- 1;
  cfg.fail_type <- "command";
  line "bc.request_dispatch_failed"
    ((let seq26_0 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(action "click")
              ~timeout_ms:40 ())) in let seq26_1 = (join_log !(cfg.publish_log)) in String.concat "|" [seq26_0; seq26_1]));
  (* result races dispatch failure *)
  let cfg, t = attached_reg () in
  cfg.publish_mode <- 1;
  cfg.outcome <- outcome_success (Json.String "raced");
  line "bc.request_dispatch_race"
    (res_s
       (BC.request t ~session_id:"s1" ~action_json:(action "click")
          ~timeout_ms:40 ()));
  (* timeout + late submit *)
  let cfg, t = attached_reg () in
  line "bc.request_timeout"
    ((let seq27_0 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(action "click")
              ~timeout_ms:40 ())) in let seq27_1 = (join_log !(cfg.publish_log)) in let seq27_2 = (bstr (BC.cancel_request t ~session_id:"s1" ~request_id:"REQ")) in String.concat "|" [seq27_0; seq27_1; seq27_2]));
  (* cancel publish raises: timeout still returns *)
  let cfg, t = attached_reg () in
  cfg.fail_next <- 1;
  cfg.fail_type <- "cancel";
  line "bc.request_cancel_publish_raises"
    ((let seq28_0 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(action "click")
              ~timeout_ms:40 ())) in let seq28_1 = (join_log !(cfg.publish_log)) in String.concat "|" [seq28_0; seq28_1]));
  (* cancel during wait *)
  let cfg, t = attached_reg () in
  cfg.publish_mode <- 3;
  let cancelled_result =
    BC.request t ~session_id:"s1" ~action_json:(action "click")
      ~timeout_ms:200 ()
  in
  join_action cfg;
  line "bc.request_cancelled"
    ((let seq29_0 = (res_s cancelled_result) in let seq29_1 = (cfg.io_observed) in let seq29_2 = (join_log !(cfg.publish_log)) in let seq29_3 = (bstr (BC.cancel_request t ~session_id:"nope" ~request_id:"REQ")) in String.concat "|" [seq29_0; seq29_1; seq29_2; seq29_3]));
  (* detach / moved / dispose / preempt during wait *)
  let wait_case name mode =
    let cfg, t = attached_reg () in
    cfg.publish_mode <- mode;
    cfg.hook_conn <- "c2";
    let wait_result =
      BC.request t ~session_id:"s1" ~action_json:(action "click")
        ~timeout_ms:2000 ()
    in
    join_action cfg;
    line name
      ((let seq30_0 = (res_s wait_result) in let seq30_1 = (status_s t "s1") in let seq30_2 = (join_log !(cfg.publish_log)) in let seq30_3 = (join_log !(cfg.revoke_log)) in String.concat "|" [seq30_0; seq30_1; seq30_2; seq30_3]))
  in
  wait_case "bc.request_detach_during" 4;
  wait_case "bc.request_moved_during" 5;
  wait_case "bc.request_dispose_during" 6;
  wait_case "bc.request_preempt_during" 7;
  (* pull command during wait *)
  let cfg, t = attached_reg () in
  cfg.publish_mode <- 8;
  cfg.outcome <- outcome_success Json.Null;
  line "bc.request_pull"
    ((let seq31_0 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(action "click")
              ~generation:7 ~files:(Json.Array [ Json.String "f" ])
              ~inspect:true ~target:(tab "t1" "u1") ~timeout_ms:2000 ())) in let seq31_1 = (cfg.io_observed) in String.concat "|" [seq31_0; seq31_1]));
  (* wrong-connection / unknown submit then timeout *)
  let cfg, t = attached_reg () in
  cfg.publish_mode <- 9;
  cfg.outcome <- outcome_success Json.Null;
  line "bc.request_wrong_submit"
    ((let seq32_0 = (res_s
           (BC.request t ~session_id:"s1" ~action_json:(action "click")
              ~timeout_ms:40 ())) in let seq32_1 = (cfg.io_observed) in String.concat "|" [seq32_0; seq32_1]));
  (* two sessions isolation *)
  let cfg = new_cfg () in
  let t = make_reg cfg in
  ignore (BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4);
  ignore (BC.attach t ~session_id:"s2" ~connection_id:"c2" ~version:4);
  ignore
    (BC.publish_state t ~session_id:"s1" ~connection_id:"c1"
       (state [ tab "t1" "u1" ] (Some "t1")));
  ignore (BC.detach t ~session_id:"s1" ~connection_id:"c1");
  cfg.publish_mode <- 2;
  cfg.outcome <- outcome_success (Json.String "s2-ok");
  line "bc.two_sessions"
    ((let seq33_0 = (status_s t "s1") in let seq33_1 = (status_s t "s2") in let seq33_2 = (tab_ids (BC.tabs_of t ~session_id:"s2")) in let seq33_3 = (res_s
           (BC.request t ~session_id:"s2" ~action_json:(action "click")
              ~timeout_ms:2000 ())) in String.concat "|" [seq33_0; seq33_1; seq33_2; seq33_3]))

let tunnel_cases () =
  let ls, port = listener () in
  (* invalid target / live errors *)
  let cfg, t = attached_reg () in
  line "bc.tunnel_invalid"
    ((let seq34_0 = (unit_s
           (match
              BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1"
                ~host:"bad host" ~port:80
            with
           | Ok _ -> Ok ()
           | Error e -> Error e)) in let seq34_1 = (unit_s
           (match
              BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1"
                ~host:"127.0.0.1" ~port:0
            with
           | Ok _ -> Ok ()
           | Error e -> Error e)) in let seq34_2 = (unit_s
           (match
              BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1"
                ~host:"127.0.0.1" ~port:65536
            with
           | Ok _ -> Ok ()
           | Error e -> Error e)) in let seq34_3 = (unit_s
           (match
              BC.tunnel_open t ~session_id:"nope" ~connection_id:"c1"
                ~host:"127.0.0.1" ~port
            with
           | Ok _ -> Ok ()
           | Error e -> Error e)) in let seq34_4 = (unit_s
           (match
              BC.tunnel_open t ~session_id:"s1" ~connection_id:"wrong"
                ~host:"127.0.0.1" ~port
            with
           | Ok _ -> Ok ()
           | Error e -> Error e)) in String.concat "|" [seq34_0; seq34_1; seq34_2; seq34_3; seq34_4]));
  (* refused *)
  let cfg, t = attached_reg () in
  let rp = closed_port () in
  let refused =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port:rp
    with
    | Ok _ -> "ok"
    | Error e ->
        (* normalize the ephemeral port *)
        let suffix = ":" ^ string_of_int rp in
        let m = e.message in
        if
          String.length m > String.length suffix
          && String.sub m (String.length m - String.length suffix)
               (String.length suffix)
             = suffix
        then
          e.code ^ ":"
          ^ String.sub m 0 (String.length m - String.length suffix)
          ^ ":9"
        else err_s e
  in
  line "bc.tunnel_refused" refused;
  (* open / read / write / eof / close *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  let peer = accept_peer ls in
  send_str peer "hello";
  let read1 = BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid in
  let write1 =
    BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid
      ~data:(BC.base64_encode "ping") ~end_:false
  in
  let got = recv_exact peer 4 in
  Unix.close peer;
  let read2 = BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid in
  line "bc.tunnel_echo"
    ((let seq35_0 = (res_s read1) in let seq35_1 = (unit_s write1) in let seq35_2 = (got) in let seq35_3 = (res_s read2) in let seq35_4 = (unit_s (BC.tunnel_close t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in let seq35_5 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in let seq35_6 = (unit_s (BC.tunnel_close t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in let seq35_7 = (unit_s
           (BC.tunnel_close t ~session_id:"s1" ~connection_id:"wrong"
              ~tunnel_id:tid)) in String.concat "|" [seq35_0; seq35_1; seq35_2; seq35_3; seq35_4; seq35_5; seq35_6; seq35_7]));
  (* eof then write end evicts *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  let peer = accept_peer ls in
  Unix.close peer;
  line "bc.tunnel_eof_write_end"
    ((let seq36_0 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in let seq36_1 = (unit_s
           (BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:tid ~data:"" ~end_:true)) in let seq36_2 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in String.concat "|" [seq36_0; seq36_1; seq36_2]));
  (* write end then write again / read still works *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  let peer = accept_peer ls in
  let w =
    BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid
      ~data:(BC.base64_encode "bye") ~end_:true
  in
  let got = recv_exact peer 3 in
  let eof = recv_eof peer in
  send_str peer "late";
  line "bc.tunnel_write_end"
    ((let seq37_0 = (unit_s w) in let seq37_1 = (got) in let seq37_2 = (bstr eof) in let seq37_3 = (unit_s
           (BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:tid ~data:(BC.base64_encode "x") ~end_:false)) in let seq37_4 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in String.concat "|" [seq37_0; seq37_1; seq37_2; seq37_3; seq37_4]));
  Unix.close peer;
  (* invalid write data / unknown tunnel *)
  let cfg, t = attached_reg () in
  line "bc.tunnel_write_invalid"
    ((let seq38_0 = (unit_s
           (BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:"nope" ~data:"!!!" ~end_:false)) in let seq38_1 = (unit_s
           (BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:"nope" ~data:(String.make 87384 'A') ~end_:false)) in let seq38_2 = (unit_s
           (BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:"nope" ~data:(BC.base64_encode "x") ~end_:false)) in let seq38_3 = (res_s
           (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:"nope")) in let seq38_4 = (unit_s
           (BC.tunnel_close t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:"nope")) in String.concat "|" [seq38_0; seq38_1; seq38_2; seq38_3; seq38_4]));
  (* exactly chunk-size write *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  let peer = accept_peer ls in
  let big = String.make BC.tunnel_chunk_bytes 'x' in
  let w =
    BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid
      ~data:(BC.base64_encode big) ~end_:false
  in
  let got = recv_exact peer BC.tunnel_chunk_bytes in
  line "bc.tunnel_write_chunk"
    (unit_s w ^ "|" ^ string_of_int (String.length got));
  Unix.close peer;
  ignore (BC.tunnel_close t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid);
  (* pending read: second read rejected *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  let peer = accept_peer ls in
  let first = ref None in
  let th =
    Thread.create
      (fun () ->
        first :=
          Some
            (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1"
               ~tunnel_id:tid))
      ()
  in
  Thread.delay 0.3;
  let second =
    BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid
  in
  send_str peer "data";
  Thread.join th;
  line "bc.tunnel_pending_read"
    ((let seq39_0 = (res_s second) in let seq39_1 = ((match !first with Some r -> res_s r | None -> "-")) in String.concat "|" [seq39_0; seq39_1]));
  Unix.close peer;
  (* close with pending read wakes it with eof *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  let peer = accept_peer ls in
  let first = ref None in
  let th =
    Thread.create
      (fun () ->
        first :=
          Some
            (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1"
               ~tunnel_id:tid))
      ()
  in
  Thread.delay 0.3;
  let closed =
    BC.tunnel_close t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid
  in
  Thread.join th;
  line "bc.tunnel_close_pending_read"
    ((let seq40_0 = (unit_s closed) in let seq40_1 = ((match !first with Some r -> res_s r | None -> "-")) in let seq40_2 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in let seq40_3 = (bstr (recv_eof peer)) in String.concat "|" [seq40_0; seq40_1; seq40_2; seq40_3]));
  Unix.close peer;
  (* recorded socket error via write failure *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  rst_peer ls;
  line "bc.tunnel_socket_error"
    ((let seq41_0 = (unit_s
           (BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:tid ~data:(BC.base64_encode "x") ~end_:false)) in let seq41_1 = (unit_s
           (BC.tunnel_write t ~session_id:"s1" ~connection_id:"c1"
              ~tunnel_id:tid ~data:(BC.base64_encode "x") ~end_:false)) in let seq41_2 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in let seq41_3 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in String.concat "|" [seq41_0; seq41_1; seq41_2; seq41_3]));
  (* read failure via RST *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  rst_peer ls;
  line "bc.tunnel_read_rst"
    ((let seq42_0 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in let seq42_1 = (res_s (BC.tunnel_read t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in String.concat "|" [seq42_0; seq42_1]));
  (* detach destroys tunnel *)
  let cfg, t = attached_reg () in
  let tid =
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok id -> id
    | Error e -> failwith (err_s e)
  in
  let peer = accept_peer ls in
  ignore (BC.detach t ~session_id:"s1" ~connection_id:"c1");
  line "bc.tunnel_detach"
    ((let seq43_0 = (bstr (recv_eof peer)) in let seq43_1 = (unit_s (BC.tunnel_close t ~session_id:"s1" ~connection_id:"c1" ~tunnel_id:tid)) in String.concat "|" [seq43_0; seq43_1]));
  Unix.close peer;
  (* tunnel during grant (attaching) *)
  let cfg = new_cfg () in
  cfg.grant_hook <- 8;
  cfg.tunnel_port <- port;
  let t = make_reg cfg in
  let r = BC.attach t ~session_id:"s1" ~connection_id:"c1" ~version:4 in
  let peer = accept_peer ls in
  line "bc.tunnel_during_grant"
    ((let seq44_0 = (attach_s r) in let seq44_1 = (cfg.observed) in let seq44_2 = (bstr (recv_eof peer)) in String.concat "|" [seq44_0; seq44_1; seq44_2]));
  Unix.close peer;
  (* max tunnels *)
  let cfg, t = attached_reg () in
  let opened = ref 0 in
  for _ = 1 to BC.max_tunnels do
    match
      BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
        ~port
    with
    | Ok _ -> incr opened
    | Error e -> failwith (err_s e)
  done;
  let over =
    BC.tunnel_open t ~session_id:"s1" ~connection_id:"c1" ~host:"127.0.0.1"
      ~port
  in
  let peers = List.init BC.max_tunnels (fun _ -> accept_peer ls) in
  ignore (BC.detach t ~session_id:"s1" ~connection_id:"c1");
  let eofs =
    List.fold_left (fun acc p -> if recv_eof p then acc + 1 else acc) 0 peers
  in
  List.iter Unix.close peers;
  line "bc.tunnel_max"
    ((let seq45_0 = (string_of_int !opened) in let seq45_1 = ((match over with Ok _ -> "ok" | Error e -> err_s e)) in let seq45_2 = (string_of_int eofs) in String.concat "|" [seq45_0; seq45_1; seq45_2]));
  Unix.close ls

let () =
  pure ();
  attach_cases ();
  request_cases ();
  tunnel_cases ();
  line "PASS" "browser_connection"
