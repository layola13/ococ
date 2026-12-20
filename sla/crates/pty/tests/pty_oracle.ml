(* Differential oracle for the pty crate. Drives the real
   lib/pty.ml + real lib/json.ml. Unported dependencies are
   stub faces (tool_bash/message/global_paths scripted,
   http_server/websocket/machine_link verbatim). The host
   process/terminal surface is injected: pty_stub.c provides
   spawn_native/resize_native over a socketpair with a fake
   pid (no real spawn), and a scripted fake daemon serves a
   real unix socket for the transport client. The SLA harness
   mirrors the same scripts into PtHost scenario for scenario. *)

external stub_set_next_pid : int -> unit = "stub_set_next_pid"
external stub_set_spawn_fail : int -> unit = "stub_set_spawn_fail"
external stub_set_resize_fail : bool -> unit = "stub_set_resize_fail"
external stub_feed : int -> string -> unit = "stub_feed"
external stub_close_peer : int -> unit = "stub_close_peer"
external stub_drain : int -> string = "stub_drain"
external stub_spawn_log : unit -> string = "stub_spawn_log"
external stub_resize_log : unit -> string = "stub_resize_log"

let esc s =
  let buf = Buffer.create (String.length s + 8) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if c = '"' then Buffer.add_string buf "\\\""
      else if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if code >= 32 && code <= 126 then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "\\x%02x" code))
    s;
  Buffer.contents buf

let out name value = Printf.printf "%s [%s]\n%!" name (esc value)
let out_raw name value = Printf.printf "%s %s\n%!" name value
let out_int name v = Printf.printf "%s %d\n%!" name v
let out_bool name v =
  Printf.printf "%s %s\n%!" name (if v then "true" else "false")
let out_opt name = function
  | Some s -> out name ("some:" ^ s)
  | None -> out name "none"
let out_opt_int name = function
  | Some v -> out_raw name ("some:" ^ string_of_int v)
  | None -> out_raw name "none"

(* Wall-clock fields are scrubbed: the oracle runs on real time,
   the SLA harness on a scripted clock. *)
let rec scrub = function
  | Json.Object fields ->
      Json.Object
        (List.map
           (fun (k, v) ->
             if
               List.mem k
                 [ "started_at"; "exited_at"; "startedAt"; "exitedAt" ]
             then (k, Json.Number "0")
             else (k, scrub v))
           fields)
  | Json.Array items -> Json.Array (List.map scrub items)
  | other -> other

let out_json name json = out_raw name (esc (Json.to_string (scrub json)))
let out_opt_json name = function
  | Some json -> out_raw name ("some:" ^ esc (Json.to_string (scrub json)))
  | None -> out_raw name "none"
let out_json_list name items =
  out_raw name
    ("["
    ^ String.concat ";" (List.map (fun j -> esc (Json.to_string (scrub j))) items)
    ^ "]")

let log_lines = ref []
let log_mutex = Mutex.create ()
let log entry =
  Mutex.lock log_mutex;
  log_lines := !log_lines @ [ entry ];
  Mutex.unlock log_mutex

let drain_log name =
  Mutex.lock log_mutex;
  let lines = !log_lines in
  log_lines := [];
  Mutex.unlock log_mutex;
  List.iteri (fun i line -> out (Printf.sprintf "%s[%d]" name i) line) lines;
  out_int (name ^ ".count") (List.length lines)

let on_event name payload =
  log ("event:" ^ name ^ ":" ^ Json.to_string (scrub payload))

let drain_spawn_log name =
  let text = stub_spawn_log () in
  let lines =
    if text = "" then []
    else
      match List.rev (String.split_on_char '\n' text) with
      | "" :: rest -> List.rev rest
      | lines -> lines
  in
  List.iteri (fun i line -> out (Printf.sprintf "%s[%d]" name i) line) lines;
  out_int (name ^ ".count") (List.length lines)

let drain_resize_log name =
  let text = stub_resize_log () in
  let lines =
    if text = "" then []
    else
      match List.rev (String.split_on_char '\n' text) with
      | "" :: rest -> List.rev rest
      | lines -> lines
  in
  out name (String.concat "," lines)

let hex_shape s =
  String.length s = 64
  && String.for_all
       (fun c -> (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
       s

let root = "/tmp/pt_oracle_root"

let rec rm_rf path =
  match Unix.lstat path with
  | exception _ -> ()
  | st ->
      if st.Unix.st_kind = Unix.S_DIR then begin
        Array.iter
          (fun name -> rm_rf (Filename.concat path name))
          (Sys.readdir path);
        Unix.rmdir path
      end
      else Unix.unlink path

let mkdir_p path =
  let rec go path =
    if path <> "" && path <> "." && not (Sys.file_exists path) then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go path

let write_file path content =
  mkdir_p (Filename.dirname path);
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let text = really_input_string ic (in_channel_length ic) in
  close_in ic;
  text

(* --- scripted fake daemon on a real unix socket --- *)

type conn_script = {
  replies : string list; (* frame payloads *)
  burst : bool; (* send all replies after the first frame *)
  delay : float;
  raw : string option; (* raw bytes instead of framed replies *)
  close_after : bool;
}

let script replies =
  { replies; burst = false; delay = 0.0; raw = None; close_after = true }

let burst replies =
  { replies; burst = true; delay = 0.0; raw = None; close_after = true }

let conn_queue : conn_script list ref = ref []
let request_log : string list ref = ref []
let fake_mutex = Mutex.create ()

let enqueue scripts =
  Mutex.lock fake_mutex;
  conn_queue := !conn_queue @ scripts;
  Mutex.unlock fake_mutex

let next_script () =
  Mutex.lock fake_mutex;
  let result =
    match !conn_queue with
    | s :: rest ->
        conn_queue := rest;
        s
    | [] -> script []
  in
  Mutex.unlock fake_mutex;
  result

let drain_requests name =
  Mutex.lock fake_mutex;
  let lines = !request_log in
  request_log := [];
  Mutex.unlock fake_mutex;
  List.iteri (fun i line -> out (Printf.sprintf "%s[%d]" name i) line) lines;
  out_int (name ^ ".count") (List.length lines)

let read_exact_fd fd count =
  let buffer = Bytes.create count in
  let rec go offset =
    if offset = count then Some (Bytes.to_string buffer)
    else
      match Unix.read fd buffer offset (count - offset) with
      | 0 -> None
      | n -> go (offset + n)
  in
  go 0

let read_frame_fd fd =
  match read_exact_fd fd 4 with
  | None -> None
  | Some header ->
      let length =
        (Char.code header.[0] lsl 24)
        lor (Char.code header.[1] lsl 16)
        lor (Char.code header.[2] lsl 8)
        lor Char.code header.[3]
      in
      read_exact_fd fd length

let write_all_fd fd bytes =
  let rec go offset =
    if offset < String.length bytes then
      go (offset + Unix.write fd (Bytes.of_string bytes) offset
            (String.length bytes - offset))
  in
  go 0

let frame_of payload =
  let length = String.length payload in
  let header = Bytes.create 4 in
  Bytes.set header 0 (Char.chr ((length lsr 24) land 0xff));
  Bytes.set header 1 (Char.chr ((length lsr 16) land 0xff));
  Bytes.set header 2 (Char.chr ((length lsr 8) land 0xff));
  Bytes.set header 3 (Char.chr (length land 0xff));
  Bytes.to_string header ^ payload

let envelope_request payload =
  match Json.parse payload with
  | Ok json -> (
      match Json.find "request" json with
      | Some request -> Json.to_string request
      | None -> payload)
  | Error _ -> payload

let serve_conn fd =
  let script = next_script () in
  (try
     if script.delay > 0.0 then Thread.delay script.delay;
     match script.raw with
     | Some bytes ->
         ignore (read_frame_fd fd);
         write_all_fd fd bytes
     | None ->
         let replies = ref script.replies in
         let rec loop () =
           match read_frame_fd fd with
           | None -> ()
           | Some payload ->
               Mutex.lock fake_mutex;
               request_log := !request_log @ [ envelope_request payload ];
               Mutex.unlock fake_mutex;
               if script.burst then begin
                 List.iter
                   (fun reply -> write_all_fd fd (frame_of reply))
                   !replies;
                 replies := [];
                 if not script.close_after then loop ()
               end
               else
                 match !replies with
                 | reply :: rest ->
                     replies := rest;
                     write_all_fd fd (frame_of reply);
                     if !replies <> [] || not script.close_after then loop ()
                 | [] -> if not script.close_after then loop ()
         in
         loop ()
   with _ -> ());
  try Unix.close fd with _ -> ()

let start_fake_daemon socket_path =
  (try Unix.unlink socket_path with _ -> ());
  mkdir_p (Filename.dirname socket_path);
  let listener = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Unix.bind listener (Unix.ADDR_UNIX socket_path);
  Unix.listen listener 64;
  ignore
    (Thread.create
       (fun () ->
         while true do
           let fd, _ = Unix.accept listener in
           ignore (Thread.create serve_conn fd)
         done)
       ())

let registration_json ~instance_id ~pid ~protocol ~socket ~token =
  Json.to_string
    (Json.Object
       [
         ("instance_id", Json.String instance_id);
         ("pid", Json.Number (string_of_int pid));
         ("protocol", Json.Number (string_of_int protocol));
         ("socket", Json.String socket);
         ("token", Json.String token);
         ("features", Json.Array [ Json.String "pty"; Json.Number "3" ]);
       ])

let pong instance_id pid =
  Json.to_string
    (Json.Object
       [
         ("type", Json.String "pong");
         ("instance_id", Json.String instance_id);
         ("pid", Json.Number (string_of_int pid));
         ("protocol", Json.Number "9");
         ("features", Json.Array []);
       ])

let owned = {|{"type":"owned"}|}
let ok_reply = {|{"type":"ok"}|}
let error_reply message =
  Json.to_string
    (Json.Object
       [ ("type", Json.String "error"); ("message", Json.String message) ])

let daemon_error_text = function
  | Pty.Persistent.Daemon_error e ->
      Printf.sprintf "daemon:%s:%s:pid=%s" e.kind e.message
        (match e.pid with Some p -> string_of_int p | None -> "-")
  | Unix.Unix_error (error, _, _) ->
      "unix:" ^ Unix.error_message error
  | exn -> "other:" ^ Printexc.to_string exn

let section_pure () =
  out_int "pure.buffer_limit" Pty.buffer_limit;
  out_int "pure.exited_limit" Pty.exited_limit;
  out_int "pure.replay_chunk" Pty.replay_chunk;
  Random.init 42;
  out "pure.uuid" (Pty.random_uuid ());
  List.iteri
    (fun i file ->
      out (Printf.sprintf "pure.shell_name[%d]" i) (Pty.shell_name file);
      out_bool (Printf.sprintf "pure.login_shell[%d]" i)
        (Pty.login_shell file))
    [
      "/bin/bash"; "/usr/bin/ZSH"; "fish"; "/bin/sh.exe"; "powershell.exe";
      "/opt/my.exe.bak"; ""; "/"; "dash"; "ksh93";
    ];
  Tool_bash.script := "/bin/zsh";
  out "pure.default_command" (Pty.default_command ());
  let env =
    Pty.environment_with [ ("B", "2"); ("NEW", "x"); ("TERM", "vt100") ]
  in
  List.iteri
    (fun i entry -> out (Printf.sprintf "pure.env[%d]" i) entry)
    env;
  out_int "pure.env.count" (List.length env);
  out "pure.meta_frame" (Pty.meta_frame 12345);
  out "pure.meta_frame0" (Pty.meta_frame 0);
  let big = String.make 200000 'a' ^ "tail" in
  let chunks = Pty.chunks big in
  out_int "pure.chunks.count" (List.length chunks);
  List.iteri
    (fun i chunk ->
      out_int (Printf.sprintf "pure.chunks.len[%d]" i)
        (String.length chunk))
    chunks;
  out_int "pure.chunks.empty" (List.length (Pty.chunks ""));
  List.iteri
    (fun i s ->
      out_bool (Printf.sprintf "pure.valid_utf8[%d]" i) (Pty.valid_utf8 s);
      out_opt (Printf.sprintf "pure.decode_input[%d]" i)
        (Pty.decode_input s))
    [
      "";
      "hello";
      "\xc3\xa9";
      "\xe2\x82\xac";
      "\xf0\x9f\x98\x80";
      "\xc0\x80";
      "\xc2";
      "\xe0\x80\x80";
      "\xed\xa0\x80";
      "\xf4\x90\x80\x80";
      "\xf5\x80\x80\x80";
      "a\x80b";
      "\xe2\x82";
    ];
  (* replay_from on a hand-built proc *)
  let proc : Pty.proc =
    {
      pid = 1;
      master = Unix.stdout;
      buffer = "0123456789";
      cursor = 25;
      exit_code = None;
      eof = false;
      closed = false;
    }
  in
  List.iteri
    (fun i cursor ->
      match Pty.replay_from proc cursor with
      | data, end_, available ->
          out (Printf.sprintf "pure.replay[%d]" i) data;
          out_int (Printf.sprintf "pure.replay.end[%d]" i) end_;
          out_int (Printf.sprintf "pure.replay.avail[%d]" i) available
      | exception Invalid_argument message ->
          out (Printf.sprintf "pure.replay[%d]" i)
            ("raised:" ^ message))
    [ None; Some (-1); Some 0; Some 10; Some 15; Some 20; Some 25;
      Some 100; Some (-2) ];
  out_bool "pure.now_ms.positive" (Pty.now_ms () > 0)

let section_ticket () =
  let store = Pty.Ticket.make ~ttl_seconds:60. () in
  let scope =
    Pty.Ticket.scope ~directory:"/work" ~workspace_id:"ws1" "pty_1"
  in
  Random.init 42;
  let ticket, expires_in = Pty.Ticket.issue store scope in
  out "ticket.issue" ticket;
  out_int "ticket.expires_in" expires_in;
  out_json "ticket.json" (Pty.Ticket.json (ticket, expires_in));
  out_bool "ticket.consume.wrong_scope"
    (Pty.Ticket.consume store (Pty.Ticket.scope "pty_2") ticket);
  out_bool "ticket.consume.ok" (Pty.Ticket.consume store scope ticket);
  out_bool "ticket.consume.again" (Pty.Ticket.consume store scope ticket);
  out_bool "ticket.consume.unknown"
    (Pty.Ticket.consume store scope "nope");
  let short = Pty.Ticket.make ~ttl_seconds:(-5.) () in
  Random.init 42;
  let ticket2, expires2 = Pty.Ticket.issue short scope in
  out_int "ticket.short.expires_in" expires2;
  out_bool "ticket.short.consume" (Pty.Ticket.consume short scope ticket2);
  let rounded = Pty.Ticket.make ~ttl_seconds:1.5 () in
  Random.init 42;
  let _, expires3 = Pty.Ticket.issue rounded scope in
  out_int "ticket.rounded.expires_in" expires3;
  (* capacity pruning of expired entries *)
  let capped : Pty.Ticket.t =
    { tickets = Hashtbl.create 4; ttl_seconds = 60.; capacity = 2 }
  in
  Hashtbl.replace capped.tickets "old1"
    { Pty.Ticket.scope; expires = Unix.gettimeofday () -. 10. };
  Hashtbl.replace capped.tickets "old2"
    { Pty.Ticket.scope; expires = Unix.gettimeofday () +. 100. };
  Random.init 42;
  let ticket4, _ = Pty.Ticket.issue capped scope in
  out_int "ticket.capped.length" (Hashtbl.length capped.tickets);
  out_bool "ticket.capped.old1_gone"
    (not (Hashtbl.mem capped.tickets "old1"));
  out_bool "ticket.capped.old2_kept" (Hashtbl.mem capped.tickets "old2");
  out_bool "ticket.capped.consume"
    (Pty.Ticket.consume capped scope ticket4)

let create_input ?command ?(args = []) ?cwd ?title ?(env = []) () :
    Pty.create_input =
  { command; args; cwd; title; env }

let section_ordinary () =
  stub_set_next_pid 910001;
  Message.Identifier.script :=
    [ "aaaaaaaaaaaaaaaaaaaaaaaaaa"; "bbbbbbbbbbbbbbbbbbbbbbbbbb";
      "cccccccccccccccccccccccccc" ];
  Tool_bash.script := "/bin/bash";
  let reg = Pty.make_registry ~on_event ~directory:"/work" () in
  out_int "ord.list.empty" (List.length (Pty.list reg));
  out_opt_json "ord.get.missing"
    (Option.map Pty.info_json (Pty.get reg "pty_nope"));
  out_bool "ord.remove.missing" (Pty.remove reg "pty_nope");
  out_bool "ord.write.missing" (Pty.write reg "pty_nope" "x");
  (match Pty.attach reg "pty_nope" ~cursor:None
           ~on_data:(fun _ -> ()) ~on_end:(fun _ -> ()) with
   | Error `Not_found -> out_raw "ord.attach.missing" "not_found"
   | Error `Exited -> out_raw "ord.attach.missing" "exited"
   | Ok _ -> out_raw "ord.attach.missing" "ok");
  let created =
    Pty.create reg
      (create_input ~args:[ "-i" ] ~env:[ ("FOO", "bar") ] ())
  in
  let info =
    match created with
    | Ok info -> info
    | Error message -> failwith ("create failed: " ^ message)
  in
  out_json "ord.created" (Pty.info_json info);
  drain_log "ord.log1";
  drain_spawn_log "ord.spawn1";
  (* attach before output: pending delivery on activate *)
  let att =
    match
      Pty.attach reg info.id ~cursor:None
        ~on_data:(fun data -> log ("on_data:" ^ info.id ^ ":0:" ^ data))
        ~on_end:(fun code ->
          log
            ("on_end:" ^ info.id ^ ":0:"
            ^ match code with Some c -> string_of_int c | None -> "none"))
    with
    | Ok att -> att
    | Error _ -> failwith "attach failed"
  in
  out "ord.attach.replay" att.replay;
  out_int "ord.attach.cursor" att.cursor;
  stub_feed info.pid "hello ";
  Pty.poll reg;
  stub_feed info.pid "world\n";
  Pty.poll reg;
  drain_log "ord.log2";
  att.activate ();
  drain_log "ord.log3";
  att.write "input1";
  out "ord.write.drain" (stub_drain info.pid);
  out_bool "ord.write.ok" (Pty.write reg info.id "input2");
  out "ord.write.drain2" (stub_drain info.pid);
  (* second subscriber that raises on data is dropped *)
  let att2 =
    match
      Pty.attach reg info.id ~cursor:(Some 6)
        ~on_data:(fun _ -> failwith "boom")
        ~on_end:(fun _ -> log "on_end:att2")
    with
    | Ok att -> att
    | Error _ -> failwith "attach2 failed"
  in
  out "ord.attach2.replay" att2.replay;
  out_int "ord.attach2.cursor" att2.cursor;
  att2.activate ();
  stub_feed info.pid "more";
  Pty.poll reg;
  drain_log "ord.log4";
  (* update title + size *)
  (match Pty.update reg info.id ~title:(Some "My Title")
           ~size:(Some (100, 40)) with
   | Some updated -> out_json "ord.updated" (Pty.info_json updated)
   | None -> out_raw "ord.updated" "none");
  drain_log "ord.log5";
  drain_resize_log "ord.resize";
  (match Pty.update reg info.id ~title:(Some "") ~size:None with
   | Some updated -> out "ord.updated.title_kept" updated.title
   | None -> out_raw "ord.updated.title_kept" "none");
  drain_log "ord.log6";
  out_opt_json "ord.update.missing"
    (Option.map Pty.info_json
       (Pty.update reg "pty_nope" ~title:(Some "x") ~size:None));
  (* exit via EOF *)
  stub_close_peer info.pid;
  Pty.poll reg;
  drain_log "ord.log7";
  out_opt_json "ord.get.exited"
    (Option.map Pty.info_json (Pty.get reg info.id));
  (match Pty.attach reg info.id ~cursor:None
           ~on_data:(fun _ -> ()) ~on_end:(fun _ -> ()) with
   | Error `Exited -> out_raw "ord.attach.exited" "exited"
   | Error `Not_found -> out_raw "ord.attach.exited" "not_found"
   | Ok _ -> out_raw "ord.attach.exited" "ok");
  out_bool "ord.write.exited" (Pty.write reg info.id "late");
  (* explicit command/title/cwd, non-login shell *)
  let created2 =
    Pty.create reg
      (create_input ~command:"/usr/bin/fish" ~args:[ "-c"; "ls" ]
         ~cwd:"/tmp" ~title:"Fish" ())
  in
  let info2 =
    match created2 with Ok info -> info | Error m -> failwith m
  in
  out_json "ord.created2" (Pty.info_json info2);
  drain_log "ord.log8";
  drain_spawn_log "ord.spawn2";
  (* detach before activate drops pending *)
  let att3 =
    match
      Pty.attach reg info2.id ~cursor:None
        ~on_data:(fun data -> log ("on_data:att3:" ^ data))
        ~on_end:(fun _ -> log "on_end:att3")
    with
    | Ok att -> att
    | Error _ -> failwith "attach3 failed"
  in
  stub_feed info2.pid "pending-data";
  Pty.poll reg;
  att3.detach ();
  att3.activate ();
  drain_log "ord.log9";
  out_bool "ord.remove.ok" (Pty.remove reg info2.id);
  drain_log "ord.log10";
  out_bool "ord.remove.again" (Pty.remove reg info2.id);
  (* spawn failure *)
  stub_set_spawn_fail 13;
  (match Pty.create reg (create_input ~command:"/bin/sh" ()) with
   | Ok _ -> out_raw "ord.create.fail" "ok"
   | Error message -> out "ord.create.fail" message);
  drain_spawn_log "ord.spawn3";
  (* shutdown with a running session *)
  let created3 = Pty.create reg (create_input ~command:"/bin/sh" ()) in
  let info3 =
    match created3 with Ok info -> info | Error m -> failwith m
  in
  let att4 =
    match
      Pty.attach reg info3.id ~cursor:None
        ~on_data:(fun _ -> ())
        ~on_end:(fun code ->
          log
            ("on_end:" ^ info3.id ^ ":0:"
            ^ match code with Some c -> string_of_int c | None -> "none"))
    with
    | Ok att -> att
    | Error _ -> failwith "attach4 failed"
  in
  att4.activate ();
  Pty.shutdown reg;
  drain_log "ord.log11";
  out_int "ord.list.after_shutdown" (List.length (Pty.list reg))

let section_ordinary_eviction () =
  stub_set_next_pid 920001;
  Message.Identifier.script :=
    List.init 27 (fun i -> Printf.sprintf "%026d" i);
  let reg = Pty.make_registry ~on_event ~directory:"/work" () in
  let infos =
    List.init 27 (fun _ ->
        match Pty.create reg (create_input ~command:"/bin/sh" ()) with
        | Ok info -> info
        | Error m -> failwith m)
  in
  drain_log "evict.log.create";
  drain_spawn_log "evict.spawn";
  List.iter (fun (info : Pty.info) -> stub_close_peer info.pid) infos;
  Pty.poll reg;
  drain_log "evict.log.poll";
  let remaining = Pty.list reg in
  out_int "evict.remaining" (List.length remaining);
  out "evict.first" (List.hd remaining).id;
  out "evict.last" (List.nth remaining (List.length remaining - 1)).id;
  Pty.shutdown reg;
  drain_log "evict.log.shutdown"

open Pty.Persistent

let pcreate ?command ?(args = []) ?cwd ?title ?(env = []) ?cols ?rows () :
    create_input =
  {
    command;
    args;
    cwd;
    title = Option.value title ~default:"";
    env;
    cols;
    rows;
  }

let event_text = function
  | Output { start; end_; data } ->
      Printf.sprintf "output:%d:%d:%s" start end_ data
  | Resized { cols; rows; generation; checkpoint } ->
      Printf.sprintf "resized:%dx%d:gen=%d:checkpoint=%s" cols rows
        generation checkpoint
  | Exited { exit_code; final_offset } ->
      Printf.sprintf "exited:%s:final=%d"
        (match exit_code with Some c -> string_of_int c | None -> "none")
        final_offset
  | Controller_changed { attachment_id; generation } ->
      Printf.sprintf "controller_changed:%s:gen=%d"
        (Option.value attachment_id ~default:"none")
        generation
  | Title_changed title -> "title_changed:" ^ title
  | Foreground_changed process ->
      "foreground_changed:" ^ Option.value process ~default:"none"

let attach_cb reg id ~cursor ~attachment_id ~role ~takeover =
  attach reg id ~cursor ~attachment_id ~role ~takeover
    ~on_event:(fun event ->
      log ("on_event:" ^ id ^ ":" ^ attachment_id ^ ":" ^ event_text event))
    ~on_end:(fun () -> log ("on_end:" ^ id ^ ":" ^ attachment_id))

let out_attachment name (att : attachment) =
  out_json (name ^ ".info") att.info;
  out (name ^ ".role") (role_string att.role);
  out_int (name ^ ".generation") att.generation;
  out_int (name ^ ".replay_requested") att.replay_requested;
  out_int (name ^ ".replay_available") att.replay_available;
  out_int (name ^ ".replay_end") att.replay_end;
  out_bool (name ^ ".replay_truncated") att.replay_truncated;
  out (name ^ ".replay_data") att.replay_data

let section_persistent_local () =
  stub_set_next_pid 930001;
  Tool_bash.script := "/bin/bash";
  let reg = make ~on_event ~daemon:false () in
  out_json_list "pl.list.empty" (list reg None);
  out_opt_json "pl.get.missing" (get reg "pty_persistent_99");
  (match create reg ~session_id:"sess1"
           (pcreate ~cwd:"/nonexistent-dir-xyz" ()) with
   | Error (`Invalid_cwd (cwd, message)) ->
       out "pl.create.invalid_cwd" (cwd ^ "|" ^ message)
   | Error (`Unavailable message) -> out "pl.create.invalid_cwd" message
   | Ok _ -> out_raw "pl.create.invalid_cwd" "ok");
  (match create reg ~session_id:"sess1"
           (pcreate ~cwd:"relative/path" ()) with
   | Error (`Invalid_cwd (cwd, message)) ->
       out "pl.create.relative_cwd" (cwd ^ "|" ^ message)
   | Error (`Unavailable message) ->
       out "pl.create.relative_cwd" message
   | Ok _ -> out_raw "pl.create.relative_cwd" "ok");
  stub_set_spawn_fail 2;
  (match create reg ~session_id:"sess1" (pcreate ~cwd:root ()) with
   | Error (`Unavailable message) -> out "pl.create.spawn_fail" message
   | Error (`Invalid_cwd (_, message)) ->
       out "pl.create.spawn_fail" message
   | Ok _ -> out_raw "pl.create.spawn_fail" "ok");
  drain_spawn_log "pl.spawn.fail";
  let created =
    create reg ~session_id:"sess1"
      (pcreate ~cwd:root ~title:"Shell" ~cols:100 ~rows:30 ())
  in
  let info = match created with Ok info -> info | Error _ -> failwith "create" in
  out_json "pl.created" info;
  drain_log "pl.log1";
  drain_spawn_log "pl.spawn1";
  let id = "pty_persistent_1" in
  (* observer attach, pending events, activate *)
  let att_obs =
    match attach_cb reg id ~cursor:0 ~attachment_id:"obs1" ~role:Observer
            ~takeover:false with
    | Ok att -> att
    | Error `Not_found -> failwith "attach obs"
  in
  out_attachment "pl.att_obs" att_obs;
  drain_log "pl.log2";
  stub_feed 930001 "hello\r\nworld";
  poll reg;
  drain_log "pl.log3";
  att_obs.activate ();
  drain_log "pl.log4";
  (* controller attach + takeover rules *)
  let att_ctl =
    match attach_cb reg id ~cursor:5 ~attachment_id:"ctl1" ~role:Controller
            ~takeover:false with
    | Ok att -> att
    | Error `Not_found -> failwith "attach ctl"
  in
  out_attachment "pl.att_ctl" att_ctl;
  drain_log "pl.log5";
  att_ctl.activate ();
  let att_ctl2 =
    match attach_cb reg id ~cursor:0 ~attachment_id:"ctl2" ~role:Controller
            ~takeover:false with
    | Ok att -> att
    | Error `Not_found -> failwith "attach ctl2"
  in
  out "pl.att_ctl2.role" (role_string att_ctl2.role);
  att_ctl2.activate ();
  let att_ctl3 =
    match attach_cb reg id ~cursor:0 ~attachment_id:"ctl3" ~role:Controller
            ~takeover:true with
    | Ok att -> att
    | Error `Not_found -> failwith "attach ctl3"
  in
  out "pl.att_ctl3.role" (role_string att_ctl3.role);
  out_int "pl.att_ctl3.generation" att_ctl3.generation;
  att_ctl3.activate ();
  drain_log "pl.log6";
  (* resize / control / input gating *)
  out_bool "pl.resize" (resize reg id ~cols:120 ~rows:40 ~attachment_id:None);
  out_bool "pl.resize.same"
    (resize reg id ~cols:120 ~rows:40 ~attachment_id:(Some "whoever"));
  out_bool "pl.control.not_controller"
    (control reg id ~attachment_id:"ctl1" ~cols:90 ~rows:20);
  out_bool "pl.control.controller"
    (control reg id ~attachment_id:"ctl3" ~cols:90 ~rows:20);
  out_bool "pl.input.not_controller"
    (input reg id ~attachment_id:"obs1" ~cols:90 ~rows:20 "nope");
  out "pl.input.drain0" (stub_drain 930001);
  out_bool "pl.input.controller"
    (input reg id ~attachment_id:"ctl3" ~cols:91 ~rows:21 "ls\n");
  out "pl.input.drain1" (stub_drain 930001);
  drain_log "pl.log7";
  drain_resize_log "pl.resize_log";
  out_bool "pl.resize.missing"
    (resize reg "pty_persistent_99" ~cols:1 ~rows:1 ~attachment_id:None);
  out_bool "pl.control.missing"
    (control reg "pty_persistent_99" ~attachment_id:"x" ~cols:1 ~rows:1);
  out_bool "pl.input.missing"
    (input reg "pty_persistent_99" ~attachment_id:"x" ~cols:1 ~rows:1 "x");
  (* rename / snapshot / read *)
  out_opt_json "pl.rename" (rename reg id (Some "Renamed"));
  drain_log "pl.log8";
  out_opt_json "pl.rename.missing" (rename reg "pty_persistent_99" None);
  stub_feed 930001 "\x1b]0;osc title\x07after-title\nsecond line";
  poll reg;
  drain_log "pl.log9";
  out_opt_json "pl.snapshot" (snapshot reg id);
  out_opt_json "pl.read" (read reg ~session_id:"sess1" ~lines:None);
  out_opt_json "pl.read.lines2" (read reg ~session_id:"sess1" ~lines:(Some 2));
  out_opt_json "pl.read.other_session"
    (read reg ~session_id:"nope" ~lines:None);
  out_opt_json "pl.snapshot.missing" (snapshot reg "pty_persistent_99");
  (* detach controller *)
  att_ctl3.detach ();
  drain_log "pl.log10";
  (* second terminal in another session, feed escapes *)
  let created2 =
    create reg ~session_id:"sess2"
      (pcreate ~command:"/bin/sh" ~cwd:"/" ~title:"Two" ())
  in
  let info2 = match created2 with Ok info -> info | Error _ -> failwith "c2" in
  out_json "pl.created2" info2;
  drain_log "pl.log11";
  drain_spawn_log "pl.spawn2";
  let id2 = "pty_persistent_2" in
  stub_feed 930002
    "a\tb\x08c\x1b[31mred\x1b[0m\rXY\n\x1b]2;t2\x1b\\done\x07bell";
  poll reg;
  out_opt_json "pl.snapshot2" (snapshot reg id2);
  out_json_list "pl.list.all" (list reg None);
  out_json_list "pl.list.sess1" (list reg (Some "sess1"));
  (* exit with subscribers: visible exit removes *)
  stub_close_peer 930002;
  let att2 =
    match attach_cb reg id2 ~cursor:0 ~attachment_id:"watcher"
            ~role:Observer ~takeover:false with
    | Ok att -> att
    | Error `Not_found -> failwith "attach watcher"
  in
  att2.activate ();
  poll reg;
  drain_log "pl.log12";
  out_opt_json "pl.get.after_visible_exit" (get reg id2);
  (* exit without subscribers stays listed *)
  let created3 =
    create reg ~session_id:"sess1" (pcreate ~command:"/bin/sh" ~cwd:"/" ())
  in
  let info3 = match created3 with Ok info -> info | Error _ -> failwith "c3" in
  out_json "pl.created3" info3;
  drain_log "pl.log13";
  drain_spawn_log "pl.spawn3";
  stub_feed 930003 "bye";
  stub_close_peer 930003;
  poll reg;
  drain_log "pl.log14";
  out_opt_json "pl.get.exited_unwatched" (get reg "pty_persistent_3");
  out_opt_json "pl.rename.clear" (rename reg id None);
  drain_log "pl.log15";
  (* foreground fallback *)
  let terminal =
    List.find (fun (t : terminal) -> t.id = id) reg.terminals
  in
  terminal.foreground <- Some "vim";
  poll reg;
  drain_log "pl.log16";
  out_opt_json "pl.get.foreground" (get reg id);
  terminal.foreground <- None;
  (* remove_session / remove / shutdown *)
  remove_session reg "sess1";
  drain_log "pl.log17";
  out_json_list "pl.list.after_remove_session" (list reg None);
  out_bool "pl.remove.missing" (remove reg "pty_persistent_99");
  shutdown reg;
  drain_log "pl.log18";
  out_json_list "pl.list.after_shutdown" (list reg None);
  out_bool "pl.handoff_prepared" (handoff_prepared reg);
  (match handoff reg with
   | None -> out_raw "pl.handoff" "none"
   | Some _ -> out_raw "pl.handoff" "some");
  detach_daemon reg;
  out_raw "pl.detach_daemon" "done"

let section_wire () =
  out_int "wire.protocol_version" protocol_version;
  out_int "wire.max_frame_bytes" max_frame_bytes;
  out_int "wire.handoff_ttl_ms" handoff_ttl_ms;
  let json =
    match Json.parse {|{"s":"x","n":42,"f":1.5,"e":1e3,"b":true}|} with
    | Ok j -> j
    | Error _ -> failwith "parse"
  in
  out_opt "wire.jstr" (jstr json "s");
  out_opt "wire.jstr.missing" (jstr json "zz");
  out_opt "wire.jstr.number" (jstr json "n");
  out_opt_int "wire.jint" (jint json "n");
  out_opt_int "wire.jint.float" (jint json "f");
  out_opt_int "wire.jint.exp" (jint json "e");
  out_opt_int "wire.jint.string" (jint json "s");
  out_opt_int "wire.jint.missing" (jint json "zz");
  out_json "wire.jnum" (jnum (-7));
  mkdir_p (root ^ "/a/b/c");
  out_bool "wire.mkdir_p.exists" (Sys.is_directory (root ^ "/a/b/c"));
  mkdir_p (root ^ "/a/b/c");
  out_raw "wire.mkdir_p.again" "ok";
  let token = random_token () in
  out_bool "wire.random_token.shape" (hex_shape token);
  out "wire.encode_frame" (encode_frame "hello");
  out "wire.encode_frame.empty" (encode_frame "");
  (match encode_frame (String.make (max_frame_bytes + 1) 'x') with
   | _ -> out_raw "wire.encode_frame.too_large" "ok"
   | exception exn -> out "wire.encode_frame.too_large" (daemon_error_text exn));
  let request =
    Json.Object [ ("op", Json.String "ping") ]
  in
  out "wire.encode_envelope" (encode_envelope "tok" request);
  (* socketpair frame IO *)
  let a, b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  write_all a (encode_frame "first");
  write_all a (encode_frame "");
  (match read_frame b with
   | Some payload -> out "wire.read_frame1" payload
   | None -> out_raw "wire.read_frame1" "none");
  (match read_frame b with
   | Some payload -> out "wire.read_frame2" payload
   | None -> out_raw "wire.read_frame2" "none");
  Unix.close a;
  (match read_frame b with
   | Some payload -> out "wire.read_frame.closed" payload
   | None -> out_raw "wire.read_frame.closed" "none");
  Unix.close b;
  let a, b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  write_all a "\x00\x00\x00\x05ab";
  Unix.close a;
  (match read_frame b with
   | _ -> out_raw "wire.read_frame.truncated" "ok"
   | exception exn ->
       out "wire.read_frame.truncated" (daemon_error_text exn));
  Unix.close b;
  let a, b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  write_all a "\xff\xff\xff\xff";
  (match read_frame b with
   | _ -> out_raw "wire.read_frame.too_large" "ok"
   | exception exn ->
       out "wire.read_frame.too_large" (daemon_error_text exn));
  Unix.close a;
  Unix.close b;
  out_json "wire.decode_response" (decode_response {|{"a":1}|});
  (match decode_response "{bad" with
   | _ -> out_raw "wire.decode_response.bad" "ok"
   | exception exn ->
       out "wire.decode_response.bad" (daemon_error_text exn));
  (match decode_response "" with
   | _ -> out_raw "wire.decode_response.empty" "ok"
   | exception exn ->
       out "wire.decode_response.empty" (daemon_error_text exn));
  out_json "wire.check_response.ok" (check_response request);
  (match check_response (Json.Object
             [ ("type", Json.String "error");
               ("message", Json.String "authentication failed") ]) with
   | _ -> out_raw "wire.check_response.auth" "ok"
   | exception exn -> out "wire.check_response.auth" (daemon_error_text exn));
  (match check_response (Json.Object
             [ ("type", Json.String "error");
               ("message", Json.String "boom") ]) with
   | _ -> out_raw "wire.check_response.error" "ok"
   | exception exn ->
       out "wire.check_response.error" (daemon_error_text exn));
  (match check_response (Json.Object [ ("type", Json.String "error") ]) with
   | _ -> out_raw "wire.check_response.no_message" "ok"
   | exception exn ->
       out "wire.check_response.no_message" (daemon_error_text exn));
  out "wire.failure.daemon"
    (daemon_error_text (failure "connect" (daemon_error "request" "keep")));
  out "wire.failure.unix"
    (daemon_error_text
       (failure "connect" (Unix.Unix_error (Unix.ENOENT, "open", "x"))));
  out "wire.failure.other"
    (daemon_error_text (failure "spawn" (Failure "oops")))

let fake_socket = root ^ "/fake.sock"

let section_one_shot () =
  start_fake_daemon fake_socket;
  let registration : registration =
    {
      instance_id = "inst1";
      pid = 777;
      protocol = 9;
      socket = fake_socket;
      token = "tok1";
      features = [];
    }
  in
  let ping = Json.Object [ ("op", Json.String "ping") ] in
  enqueue [ script [ pong "inst1" 777 ] ];
  out_json "oneshot.pong" (one_shot registration ping);
  drain_requests "oneshot.requests1";
  enqueue [ script [ error_reply "authentication failed" ] ];
  (match one_shot registration ping with
   | _ -> out_raw "oneshot.auth_error" "ok"
   | exception exn -> out "oneshot.auth_error" (daemon_error_text exn));
  enqueue [ script [ error_reply "no such terminal" ] ];
  (match one_shot registration ping with
   | _ -> out_raw "oneshot.request_error" "ok"
   | exception exn -> out "oneshot.request_error" (daemon_error_text exn));
  enqueue [ script [] ];
  (match one_shot registration ping with
   | _ -> out_raw "oneshot.closed" "ok"
   | exception exn -> out "oneshot.closed" (daemon_error_text exn));
  enqueue
    [ { (script []) with raw = Some "\x00\x00\x00\x05ab" } ];
  (match one_shot registration ping with
   | _ -> out_raw "oneshot.truncated" "ok"
   | exception exn -> out "oneshot.truncated" (daemon_error_text exn));
  enqueue [ script [ "not json" ] ];
  (match one_shot registration ping with
   | _ -> out_raw "oneshot.bad_json" "ok"
   | exception exn -> out "oneshot.bad_json" (daemon_error_text exn));
  drain_requests "oneshot.requests2";
  let missing = { registration with socket = root ^ "/missing.sock" } in
  (match one_shot missing ping with
   | _ -> out_raw "oneshot.connect_error" "ok"
   | exception exn -> out "oneshot.connect_error" (daemon_error_text exn));
  enqueue [ { (script [ pong "inst1" 777 ]) with delay = 5.3 } ];
  (match one_shot registration ping with
   | _ -> out_raw "oneshot.timeout" "ok"
   | exception exn -> out "oneshot.timeout" (daemon_error_text exn));
  Thread.delay 0.6;
  drain_requests "oneshot.requests3"

let section_discover () =
  let dir = root ^ "/disc1" in
  mkdir_p dir;
  (match discover_in dir with
   | _ -> out_raw "disc.missing" "ok"
   | exception exn -> out "disc.missing" (daemon_error_text exn));
  write_file (dir ^ "/service.json") "{oops";
  (match discover_in dir with
   | _ -> out_raw "disc.bad_json" "ok"
   | exception exn -> out "disc.bad_json" (daemon_error_text exn));
  write_file (dir ^ "/service.json") {|{"instance_id":"x"}|};
  (match discover_in dir with
   | _ -> out_raw "disc.incomplete" "ok"
   | exception exn -> out "disc.incomplete" (daemon_error_text exn));
  write_file (dir ^ "/service.json")
    (registration_json ~instance_id:"inst9" ~pid:888 ~protocol:8
       ~socket:fake_socket ~token:"tok9");
  (match discover_in dir with
   | _ -> out_raw "disc.protocol_mismatch" "ok"
   | exception exn ->
       out "disc.protocol_mismatch" (daemon_error_text exn));
  write_file (dir ^ "/service.json")
    (registration_json ~instance_id:"inst9" ~pid:888 ~protocol:9
       ~socket:fake_socket ~token:"tok9");
  enqueue [ script [ pong "other" 888 ] ];
  (match discover_in dir with
   | _ -> out_raw "disc.ping_mismatch" "ok"
   | exception exn -> out "disc.ping_mismatch" (daemon_error_text exn));
  enqueue [ script [ error_reply "authentication failed" ] ];
  (match discover_in dir with
   | _ -> out_raw "disc.ping_auth" "ok"
   | exception exn -> out "disc.ping_auth" (daemon_error_text exn));
  enqueue [ script [ pong "inst9" 888 ] ];
  let registration = discover_in dir in
  out "disc.ok.instance" registration.instance_id;
  out_int "disc.ok.pid" registration.pid;
  out_int "disc.ok.protocol" registration.protocol;
  out "disc.ok.socket" registration.socket;
  out "disc.ok.token" registration.token;
  out "disc.ok.features" (String.concat "," registration.features);
  drain_requests "disc.requests"

let process_json ?(id = 5) ?(mode = "pty") ?(group = "sess1")
    ?(status = "running") () =
  Json.to_string
    (Json.Object
       [
         ("id", Json.Number (string_of_int id));
         ("mode", Json.String mode);
         ("pid", Json.Number "12345");
         ( "command",
           Json.Array [ Json.String "/bin/bash"; Json.String "-l" ] );
         ("cwd", Json.String "/work");
         ("group_id", Json.String group);
         ( "lifecycle",
           Json.Object
             ([ ("status", Json.String status) ]
             @
             if status = "exited" then
               [ ("exit_code", Json.Number "3") ]
             else []) );
         ("output_head", Json.Number "10");
         ("output_tail", Json.Number "99");
         ("started_at", Json.Number "111");
         ("exited_at", Json.Null);
         ( "pty",
           Json.Object
             [
               ("title", Json.String "Daemon Shell");
               ("user_title", Json.String "User Title");
               ("foreground_process", Json.String "vim");
               ("cols", Json.Number "100");
               ("rows", Json.Number "30");
             ] );
         ( "pipe",
           Json.Object
             [
               ("output_path", Json.String "/tmp/out.log");
               ("output_lines", Json.Number "7");
               ("metadata", Json.Object [ ("k", Json.String "v") ]);
             ] );
       ])

let processes_reply processes =
  {|{"type":"processes","processes":[|}
  ^ String.concat "," processes ^ "]}"

let process_reply process =
  {|{"type":"process","process":|} ^ process ^ "}"

let created_reply process =
  {|{"type":"created","process":|} ^ process ^ "}"

let setup_daemon_reg name =
  Random.init 42;
  let expected_dir = "67719ba9-b218-470c-a691-b3f965191c68" in
  let daemon_root = root ^ "/" ^ name in
  let directory = daemon_root ^ "/" ^ expected_dir in
  mkdir_p directory;
  write_file (directory ^ "/service.json")
    (registration_json ~instance_id:"instD" ~pid:999 ~protocol:9
       ~socket:fake_socket ~token:"tokD");
  enqueue
    [
      script [ pong "instD" 999 ];
      {
        (script
           [
             owned;
             {|{"type":"handoff","ticket":"ticket-xyz","expires_at":9999999999999}|};
           ])
        with
        close_after = false
      };
    ];
  let reg = make ~on_event ~root:daemon_root () in
  (* first list triggers discover + claim *)
  enqueue [ script [ processes_reply [] ] ];
  let initial = list reg None in
  out_int (name ^ ".setup.list") (List.length initial);
  drain_requests (name ^ ".setup.requests");
  reg

let section_daemon_registry () =
  let reg = setup_daemon_reg "daemonroot" in
  enqueue
    [
      script
        [
          processes_reply
            [
              process_json ();
              process_json ~id:6 ~mode:"pipe" ();
              process_json ~id:7 ~group:"other" ~status:"exited" ();
            ];
        ];
    ];
  out_json_list "dr.list" (list reg None);
  enqueue
    [
      script
        [
          processes_reply
            [ process_json (); process_json ~id:7 ~group:"other" () ];
        ];
    ];
  out_json_list "dr.list.sess1" (list reg (Some "sess1"));
  enqueue [ script [ process_reply (process_json ()) ] ];
  out_opt_json "dr.get" (get reg "pty_persistent_5");
  out_opt_json "dr.get.bad_id" (get reg "nope");
  enqueue [ script [ process_reply (process_json ~mode:"pipe" ()) ] ];
  out_opt_json "dr.get.pipe_mode" (get reg "pty_persistent_5");
  enqueue [ script [ error_reply "terminal 5 not found" ] ];
  out_opt_json "dr.get.not_found" (get reg "pty_persistent_5");
  enqueue [ script [ created_reply (process_json ~id:8 ()) ] ];
  (match create reg ~session_id:"sess1"
           (pcreate ~cwd:root ~title:"New" ()) with
   | Ok info -> out_json "dr.create" info
   | Error (`Unavailable m) -> out "dr.create" m
   | Error (`Invalid_cwd (_, m)) -> out "dr.create" m);
  drain_log "dr.log1";
  (match create reg ~session_id:"sess1"
           (pcreate ~cwd:"/nonexistent-dir-xyz" ()) with
   | Ok _ -> out_raw "dr.create.invalid_cwd" "ok"
   | Error (`Invalid_cwd (cwd, m)) ->
       out "dr.create.invalid_cwd" (cwd ^ "|" ^ m)
   | Error (`Unavailable m) -> out "dr.create.invalid_cwd" m);
  enqueue [ script [ {|{"type":"weird"}|} ] ];
  (match create reg ~session_id:"sess1" (pcreate ~cwd:root ()) with
   | Ok _ -> out_raw "dr.create.weird" "ok"
   | Error (`Unavailable m) -> out "dr.create.weird" m
   | Error (`Invalid_cwd (_, m)) -> out "dr.create.weird" m);
  enqueue [ script [ {|{"type":"created"}|} ] ];
  (match create reg ~session_id:"sess1" (pcreate ~cwd:root ()) with
   | Ok _ -> out_raw "dr.create.no_process" "ok"
   | Error (`Unavailable m) -> out "dr.create.no_process" m
   | Error (`Invalid_cwd (_, m)) -> out "dr.create.no_process" m);
  enqueue [ script [ error_reply "daemon says no" ] ];
  (match create reg ~session_id:"sess1" (pcreate ~cwd:root ()) with
   | Ok _ -> out_raw "dr.create.error" "ok"
   | Error (`Unavailable m) -> out "dr.create.error" m
   | Error (`Invalid_cwd (_, m)) -> out "dr.create.error" m);
  (* resize/control/input via daemon_command (get + command) *)
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ ok_reply ];
      script [ process_reply (process_json ()) ];
      script [ ok_reply ];
      script [ process_reply (process_json ()) ];
      script [ ok_reply ];
    ];
  out_bool "dr.resize"
    (resize reg "pty_persistent_5" ~cols:111 ~rows:33
       ~attachment_id:(Some "att1"));
  out_bool "dr.control"
    (control reg "pty_persistent_5" ~attachment_id:"att1" ~cols:112
       ~rows:34);
  out_bool "dr.input"
    (input reg "pty_persistent_5" ~attachment_id:"att1" ~cols:112
       ~rows:34 "echo hi\n");
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ {|{"type":"nope"}|} ];
    ];
  out_bool "dr.resize.not_ok"
    (resize reg "pty_persistent_5" ~cols:1 ~rows:1 ~attachment_id:None);
  enqueue [ script [ error_reply "terminal 5 not found" ] ];
  out_bool "dr.resize.not_found"
    (resize reg "pty_persistent_5" ~cols:1 ~rows:1 ~attachment_id:None);
  (* rename *)
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ ok_reply ];
      script [ process_reply (process_json ()) ];
    ];
  out_opt_json "dr.rename" (rename reg "pty_persistent_5" (Some "New Name"));
  drain_log "dr.log2";
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ {|{"type":"nope"}|} ];
    ];
  out_opt_json "dr.rename.not_ok" (rename reg "pty_persistent_5" None);
  (* snapshot *)
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script
        [
          {|{"type":"snapshot","process":|} ^ process_json ()
          ^ {|,"text":"line1\nline2","checkpoint_base64":"aGk=","cursor_x":3,"cursor_y":1}|};
        ];
    ];
  out_opt_json "dr.snapshot" (snapshot reg "pty_persistent_5");
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ {|{"type":"snapshot"}|} ];
    ];
  out_opt_json "dr.snapshot.no_process" (snapshot reg "pty_persistent_5");
  (* read (current set by resize) *)
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script
        [
          {|{"type":"rows","process":|} ^ process_json ()
          ^ {|,"lines":["a","b"],"cursor_x":1,"cursor_y":0}|};
        ];
    ];
  out_opt_json "dr.read" (read reg ~session_id:"sess1" ~lines:(Some 2));
  out_opt_json "dr.read.no_current"
    (read reg ~session_id:"ghost" ~lines:None);
  (* remove *)
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ ok_reply ];
    ];
  out_bool "dr.remove" (remove reg "pty_persistent_5");
  drain_log "dr.log3";
  (* remove_session *)
  enqueue
    [
      script
        [ processes_reply [ process_json ~id:9 (); process_json ~id:10 () ] ];
      script [ process_reply (process_json ~id:9 ()) ];
      script [ ok_reply ];
      script [ process_reply (process_json ~id:10 ()) ];
      script [ ok_reply ];
    ];
  remove_session reg "sess1";
  drain_log "dr.log4";
  drain_requests "dr.requests";
  (* handoff over the owner connection, then shutdown *)
  (match handoff reg with
   | Some json -> out_json "dr.handoff" json
   | None -> out_raw "dr.handoff" "none");
  out_bool "dr.handoff_prepared.before" (handoff_prepared reg);
  enqueue
    [
      script [ ok_reply ];
      script [];
    ];
  shutdown reg;
  out_bool "dr.handoff_prepared.after_shutdown" (handoff_prepared reg);
  drain_requests "dr.requests.shutdown";
  (* list after shutdown: registration cleared, rediscover fails
     because the ping connection closes *)
  enqueue [ script [] ];
  out_json_list "dr.list.after_shutdown" (list reg None);
  drain_requests "dr.requests.after"

let section_transport () =
  let reg = setup_daemon_reg "transportroot" in
  (* registration-error retry: one_shot auth error clears the
     registration, attempt rediscovers + claims + retries *)
  enqueue
    [
      script [ error_reply "authentication failed" ];
      script [ pong "instD" 999 ];
      script [ processes_reply [ process_json () ] ];
    ];
  out_json_list "tr.list.retry" (list reg None);
  drain_requests "tr.requests.retry";
  (* handoff over owner connection (second reply scripted in
     setup for the first owner; this owner came from retry, so
     use a fresh registry) *)
  let reg2 = setup_daemon_reg "handoffroot" in
  (match handoff reg2 with
   | Some json -> out_json "tr.handoff" json
   | None -> out_raw "tr.handoff" "none");
  out_bool "tr.handoff_prepared" (handoff_prepared reg2);
  drain_requests "tr.requests.handoff";
  enqueue [ script [ ok_reply ]; script [] ];
  shutdown reg2;
  out_bool "tr.handoff_prepared.after" (handoff_prepared reg2);
  drain_requests "tr.requests.shutdown";
  (* detach then connect_transport closed *)
  detach_daemon reg;
  (match reg.daemon with
   | Some transport -> (
       match connect_transport transport false with
       | _ -> out_raw "tr.connect.closed" "ok"
       | exception exn -> out "tr.connect.closed" (daemon_error_text exn))
   | None -> out_raw "tr.connect.closed" "local");
  out_json_list "tr.list.detached" (list reg None);
  (* incompatible daemon *)
  Random.init 42;
  let reg3 = make ~on_event ~root:(root ^ "/emptyroot") () in
  (match reg3.daemon with
   | Some transport ->
       transport.incompatible <-
         Some
           {
             kind = "protocol";
             message = "opencode-pty protocol mismatch: daemon=8, client=9";
             pid = Some 555;
           };
       (match connect_transport transport true with
        | _ -> out_raw "tr.connect.incompatible" "ok"
        | exception exn ->
            out "tr.connect.incompatible" (daemon_error_text exn))
   | None -> out_raw "tr.connect.incompatible" "local");
  (* request_daemon connect error, start=false and start=true
     with an unspawnable daemon binary *)
  Unix.putenv "OPENCODE_PTY_BIN" "/nonexistent-dir-xyz/opencode-pty";
  Random.init 42;
  let reg4 = make ~on_event ~root:(root ^ "/emptyroot2") () in
  (match reg4.daemon with
   | Some transport -> (
       (match
          request_daemon transport
            (Json.Object [ ("op", Json.String "list") ])
        with
        | _ -> out_raw "tr.request.no_start" "ok"
        | exception exn -> out "tr.request.no_start" (daemon_error_text exn));
       match
         request_daemon transport ~start:true
           (Json.Object [ ("op", Json.String "list") ])
       with
       | _ -> out_raw "tr.request.start_spawn_fail" "ok"
       | exception exn ->
           out "tr.request.start_spawn_fail" (daemon_error_text exn))
   | None -> out_raw "tr.request" "local");
  (* spawn_daemon / start_daemon spawn failure, find_on_path *)
  (match reg4.daemon with
   | Some transport -> (
       (match spawn_daemon transport with
        | _ -> out_raw "tr.spawn_daemon.fail" "ok"
        | exception exn -> out "tr.spawn_daemon.fail" (daemon_error_text exn));
       match start_daemon transport with
       | _ -> out_raw "tr.start_daemon.fail" "ok"
       | exception exn -> out "tr.start_daemon.fail" (daemon_error_text exn))
   | None -> out_raw "tr.spawn" "local");
  Unix.putenv "OPENCODE_PTY_BIN" "";
  let bindir = root ^ "/bin" in
  mkdir_p bindir;
  write_file (bindir ^ "/mytool") "#!/bin/sh\n";
  Unix.chmod (bindir ^ "/mytool") 0o755;
  write_file (bindir ^ "/notexec") "x";
  Unix.chmod (bindir ^ "/notexec") 0o644;
  Unix.putenv "PATH" ("/nonexistent:" ^ bindir);
  out_opt "tr.find_on_path" (find_on_path "mytool");
  out_opt "tr.find_on_path.notexec" (find_on_path "notexec");
  out_opt "tr.find_on_path.missing" (find_on_path "ghost-tool");
  out_opt "tr.find_on_path.slash" (find_on_path (bindir ^ "/mytool"));
  out_opt "tr.find_on_path.slash_missing" (find_on_path (bindir ^ "/ghost"))

let section_daemon_attach () =
  let reg = setup_daemon_reg "attachroot" in
  let output_frame =
    let frame = Bytes.create 22 in
    Bytes.set frame 0 '\000';
    Bytes.set frame 8 '\x05';
    Bytes.set frame 16 '\x0a';
    Bytes.blit_string "hello" 0 frame 17 5;
    Bytes.to_string frame
  in
  enqueue
    [
      script [ process_reply (process_json ()) ];
      burst
        [
          {|{"type":"attached","process":|} ^ process_json ()
          ^ {|,"role":"controller","generation":3,"requested_offset":5,"available_offset":10,"end_offset":99,"truncated":true,"replay_base64":"aGVsbG8="}|};
          output_frame;
          {|{"type":"resized","cols":80,"rows":24,"generation":4,"checkpoint_base64":"Y2s="}|};
          {|{"type":"controller_changed","attachment_id":null,"generation":5}|};
          {|{"type":"title_changed","title":"New Title"}|};
          {|{"type":"foreground_process_changed","process":"htop"}|};
          {|{"type":"exited","exit_code":7,"final_offset":99}|};
        ];
      script [ process_reply (process_json ()) ];
      script [ ok_reply ];
    ];
  let att =
    match attach_cb reg "pty_persistent_5" ~cursor:5
            ~attachment_id:"attD" ~role:Controller ~takeover:false with
    | Ok att -> att
    | Error `Not_found -> failwith "daemon attach"
  in
  out_attachment "da.att" att;
  att.activate ();
  Thread.delay 0.8;
  drain_log "da.log";
  drain_requests "da.requests";
  att.detach ();
  out_raw "da.detach" "done";
  (* attach not found / subscribe error *)
  enqueue [ script [ error_reply "terminal 5 not found" ] ];
  (match attach_cb reg "pty_persistent_5" ~cursor:0
           ~attachment_id:"x" ~role:Observer ~takeover:false with
   | Ok _ -> out_raw "da.attach.not_found" "ok"
   | Error `Not_found -> out_raw "da.attach.not_found" "not_found");
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ error_reply "authentication failed" ];
    ];
  (match attach_cb reg "pty_persistent_5" ~cursor:0
           ~attachment_id:"x" ~role:Observer ~takeover:false with
   | Ok _ -> out_raw "da.attach.auth_error" "ok"
   | Error `Not_found -> out_raw "da.attach.auth_error" "not_found");
  enqueue
    [
      script [ process_reply (process_json ()) ];
      script [ {|{"type":"weird"}|} ];
    ];
  (match attach_cb reg "pty_persistent_5" ~cursor:0
           ~attachment_id:"x" ~role:Observer ~takeover:false with
   | Ok _ -> out_raw "da.attach.weird" "ok"
   | Error `Not_found -> out_raw "da.attach.weird" "not_found");
  drain_requests "da.requests2"

let pipe_input ?(program = "mytool") () : pipe_create_input =
  {
    program;
    args = [ "--flag" ];
    cwd = root;
    env = [ ("PATH", root ^ "/bin") ];
    group_id = "sess1";
    output_path = root ^ "/pipe-out.log";
    metadata = Json.Object [ ("k", Json.String "v") ];
  }

let section_pipe_daemon () =
  let reg = setup_daemon_reg "piperoot" in
  enqueue [ script [ created_reply (process_json ~id:11 ~mode:"pipe" ()) ] ];
  (match create_pipe reg (pipe_input ()) with
   | Ok info -> out_json "pd.create" info
   | Error (`Request m) -> out "pd.create" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.create" ("unavailable:" ^ m));
  enqueue
    [
      script
        [
          {|{"type":"exited","exit_code":0,"final_offset":42,"output_lines":3,"exited_at":123}|};
        ];
    ];
  (match wait_pipe reg 11 with
   | Ok info -> out_json "pd.wait" info
   | Error (`Request m) -> out "pd.wait" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.wait" ("unavailable:" ^ m));
  enqueue [ script [ ok_reply ] ];
  (match signal_pipe reg 11 "SIGTERM" with
   | Ok () -> out_raw "pd.signal" "ok"
   | Error (`Request m) -> out "pd.signal" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.signal" ("unavailable:" ^ m));
  enqueue [ script [ ok_reply ] ];
  (match set_pipe_metadata reg 11
           (Json.Object [ ("x", Json.Number "1") ]) with
   | Ok () -> out_raw "pd.set_metadata" "ok"
   | Error (`Request m) -> out "pd.set_metadata" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.set_metadata" ("unavailable:" ^ m));
  enqueue [ script [ {|{"type":"weird"}|} ] ];
  (match terminate_pipe reg 11 with
   | Ok () -> out_raw "pd.terminate.weird" "ok"
   | Error (`Request m) -> out "pd.terminate.weird" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pd.terminate.weird" ("unavailable:" ^ m));
  enqueue
    [
      script
        [
          processes_reply
            [ process_json ~id:11 ~mode:"pipe" ();
              process_json ~id:12 ~mode:"pipe" ~status:"exited" () ];
        ];
    ];
  (match list_pipes reg with
   | Ok infos -> out_json_list "pd.list" infos
   | Error (`Request m) -> out "pd.list" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.list" ("unavailable:" ^ m));
  enqueue [ script [ error_reply "pipe blew up" ] ];
  (match create_pipe reg (pipe_input ()) with
   | Ok _ -> out_raw "pd.create.error" "ok"
   | Error (`Request m) -> out "pd.create.error" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.create.error" ("unavailable:" ^ m));
  enqueue [ script [] ];
  (match create_pipe reg (pipe_input ()) with
   | Ok _ -> out_raw "pd.create.closed" "ok"
   | Error (`Request m) -> out "pd.create.closed" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pd.create.closed" ("unavailable:" ^ m));
  (* wait registration retry *)
  enqueue
    [
      script [ error_reply "authentication failed" ];
      script [ pong "instD" 999 ];
      script [ {|{"type":"exited","exit_code":1,"final_offset":0}|} ];
    ];
  (match wait_pipe reg 11 with
   | Ok info -> out_json "pd.wait.retry" info
   | Error (`Request m) -> out "pd.wait.retry" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.wait.retry" ("unavailable:" ^ m));
  enqueue [ script [ {|{"type":"weird"}|} ] ];
  (match wait_pipe reg 11 with
   | Ok _ -> out_raw "pd.wait.weird" "ok"
   | Error (`Request m) -> out "pd.wait.weird" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pd.wait.weird" ("unavailable:" ^ m));
  drain_requests "pd.requests"

let handoff_json directory instance_id ticket expires_at =
  Json.Object
    [
      ("directory", Json.String directory);
      ("instanceID", Json.String instance_id);
      ("ticket", Json.String ticket);
      ("expiresAt", Json.Number (string_of_int expires_at));
    ]

let section_make_handoff () =
  let directory = root ^ "/handoffdir" in
  mkdir_p directory;
  write_file (directory ^ "/service.json")
    (registration_json ~instance_id:"instH" ~pid:444 ~protocol:9
       ~socket:fake_socket ~token:"tokH");
  enqueue
    [
      script [ pong "instH" 444 ];
      { (script [ owned ]) with close_after = false };
    ];
  Random.init 42;
  let reg =
    make ~on_event ~root:(root ^ "/makeroot")
      ~handoff:(handoff_json directory "instH" "ticket-1" 9999999999999)
      ()
  in
  (match reg.daemon with
   | Some transport ->
       out "mh.ok.dir_id" transport.dir_id;
       (match transport.registration with
        | Some registration ->
            out "mh.ok.instance" registration.instance_id
        | None -> out_raw "mh.ok.instance" "none");
       out_bool "mh.ok.owner" (transport.owner <> None)
   | None -> out_raw "mh.ok" "local");
  drain_requests "mh.requests.ok";
  (* expired *)
  Random.init 42;
  let reg2 =
    make ~on_event ~root:(root ^ "/makeroot2")
      ~handoff:(handoff_json directory "instH" "ticket-1" 1) ()
  in
  (match reg2.daemon with
   | Some transport ->
       out_bool "mh.expired.abandoned"
         (transport.dir_id <> "handoffdir"
         && transport.registration = None)
   | None -> out_raw "mh.expired" "local");
  (* instance mismatch: shutdown one_shot to the found daemon *)
  enqueue [ script [ pong "instH" 444 ]; script [ ok_reply ] ];
  Random.init 42;
  let reg3 =
    make ~on_event ~root:(root ^ "/makeroot3")
      ~handoff:(handoff_json directory "other" "ticket-1" 9999999999999)
      ()
  in
  (match reg3.daemon with
   | Some transport ->
       out_bool "mh.mismatch.abandoned" (transport.registration = None)
   | None -> out_raw "mh.mismatch" "local");
  drain_requests "mh.requests.mismatch";
  (* discover failure *)
  Random.init 42;
  let reg4 =
    make ~on_event ~root:(root ^ "/makeroot4")
      ~handoff:
        (handoff_json (root ^ "/no-such-dir") "instH" "t" 9999999999999)
      ()
  in
  (match reg4.daemon with
   | Some transport ->
       out_bool "mh.discover_fail.abandoned"
         (transport.registration = None)
   | None -> out_raw "mh.discover_fail" "local");
  (* claim failure *)
  enqueue
    [
      script [ pong "instH" 444 ];
      script [ error_reply "invalid handoff ticket" ];
      script [ ok_reply ];
    ];
  Random.init 42;
  let reg5 =
    make ~on_event ~root:(root ^ "/makeroot5")
      ~handoff:(handoff_json directory "instH" "bad" 9999999999999) ()
  in
  (match reg5.daemon with
   | Some transport ->
       out_bool "mh.claim_fail.abandoned" (transport.registration = None)
   | None -> out_raw "mh.claim_fail" "local");
  drain_requests "mh.requests.claim_fail";
  (* default root from Global_paths *)
  Global_paths.script_state := root ^ "/globalstate";
  Random.init 42;
  let reg6 = make ~on_event () in
  (match reg6.daemon with
   | Some transport ->
       out "mh.default_root" transport.root;
       out "mh.default_dir_id" transport.dir_id
   | None -> out_raw "mh.default" "local")

let section_pipe_local () =
  let reg = make ~on_event ~daemon:false () in
  (match create_pipe reg { (pipe_input ()) with cwd = "relative" } with
   | Ok _ -> out_raw "pipe.create.relative" "ok"
   | Error (`Request m) -> out "pipe.create.relative" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.create.relative" ("unavailable:" ^ m));
  let link = root ^ "/pipe-link.log" in
  (try Unix.unlink link with _ -> ());
  Unix.symlink (root ^ "/pipe-target.log") link;
  (match
     create_pipe reg { (pipe_input ()) with output_path = link }
   with
   | Ok _ -> out_raw "pipe.create.symlink" "ok"
   | Error (`Request m) -> out "pipe.create.symlink" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.create.symlink" ("unavailable:" ^ m));
  (match create_pipe reg (pipe_input ~program:"ghost-tool" ()) with
   | Ok _ -> out_raw "pipe.create.not_found" "ok"
   | Error (`Request m) -> out "pipe.create.not_found" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.create.not_found" ("unavailable:" ^ m));
  out_opt "pipe.resolve.slash" (resolve_program [] (root ^ "/bin/mytool"));
  out_opt "pipe.resolve.slash_noexec"
    (resolve_program [] (root ^ "/bin/notexec"));
  out_opt "pipe.resolve.path"
    (resolve_program [ ("PATH", root ^ "/bin") ] "mytool");
  out_opt "pipe.resolve.default_path" (resolve_program [] "sh");
  List.iteri
    (fun i signal ->
      out (Printf.sprintf "pipe.signal_name[%d]" i) (signal_name signal))
    [ Sys.sigterm; Sys.sigint; Sys.sigkill; Sys.sighup; 42 ];
  List.iteri
    (fun i name ->
      out_opt_int (Printf.sprintf "pipe.signal_of_name[%d]" i)
        (signal_of_name name))
    [ "SIGTERM"; "SIGINT"; "SIGKILL"; "SIGHUP"; "bogus" ];
  (* hand-built pipe process: poll/count/wait/signal/terminate *)
  let output_path = root ^ "/manual-pipe.log" in
  write_file output_path "line1\nline2\npartial";
  let pipe : pipe_process =
    {
      pipe_id = 21;
      pipe_pid = Some 987654;
      pipe_command = [ "mytool"; "--flag" ];
      pipe_cwd = root;
      group_id = "sess1";
      lifecycle = "running";
      pipe_exit_code = None;
      pipe_signal = None;
      fail_message = None;
      output_tail = 0;
      output_path;
      output_lines = 0;
      output_error = None;
      metadata = Json.Object [ ("k", Json.String "v") ];
      pipe_started_at = 111;
      pipe_exited_at = None;
      counted_offset = 0;
    }
  in
  reg.pipes <- [ pipe ];
  (match list_pipes reg with
   | Ok infos -> out_json_list "pipe.list.running" infos
   | Error _ -> out_raw "pipe.list.running" "error");
  out_int "pipe.counted.lines" pipe.output_lines;
  out_int "pipe.counted.tail" pipe.output_tail;
  out "pipe.lifecycle.after_poll" pipe.lifecycle;
  (match wait_pipe reg 21 with
   | Ok info -> out_json "pipe.wait" info
   | Error (`Request m) -> out "pipe.wait" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pipe.wait" ("unavailable:" ^ m));
  (match wait_pipe reg 99 with
   | Ok _ -> out_raw "pipe.wait.missing" "ok"
   | Error (`Request m) -> out "pipe.wait.missing" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.wait.missing" ("unavailable:" ^ m));
  (match signal_pipe reg 21 "SIGTERM" with
   | Ok () -> out_raw "pipe.signal" "ok"
   | Error (`Request m) -> out "pipe.signal" ("request:" ^ m)
   | Error (`Unavailable m) -> out "pipe.signal" ("unavailable:" ^ m));
  (match signal_pipe reg 21 "SIGHUP" with
   | Ok () -> out_raw "pipe.signal.unsupported" "ok"
   | Error (`Request m) -> out "pipe.signal.unsupported" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.signal.unsupported" ("unavailable:" ^ m));
  (match signal_pipe reg 99 "SIGTERM" with
   | Ok () -> out_raw "pipe.signal.missing" "ok"
   | Error (`Request m) -> out "pipe.signal.missing" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.signal.missing" ("unavailable:" ^ m));
  (match set_pipe_metadata reg 21 (Json.Object [ ("x", Json.Number "2") ])
   with
   | Ok () -> out_raw "pipe.set_metadata" "ok"
   | Error _ -> out_raw "pipe.set_metadata" "error");
  (match list_pipes reg with
   | Ok infos -> out_json_list "pipe.list.exited" infos
   | Error _ -> out_raw "pipe.list.exited" "error");
  (* output error arm *)
  let pipe2 =
    { pipe with
      pipe_id = 22;
      pipe_pid = None;
      lifecycle = "running";
      output_path = root ^ "/missing-output.log";
      output_lines = 0;
      output_tail = 0;
      counted_offset = 0;
      output_error = None;
      pipe_exited_at = None;
    }
  in
  reg.pipes <- [ pipe2 ];
  poll_pipes reg;
  out_opt "pipe.output_error" pipe2.output_error;
  out "pipe.lifecycle.no_pid" pipe2.lifecycle;
  (match terminate_pipe reg 22 with
   | Ok () -> out_raw "pipe.terminate" "ok"
   | Error _ -> out_raw "pipe.terminate" "error");
  out_int "pipe.count.after_terminate" (List.length reg.pipes);
  (match terminate_pipe reg 22 with
   | Ok () -> out_raw "pipe.terminate.again" "ok"
   | Error (`Request m) -> out "pipe.terminate.again" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.terminate.again" ("unavailable:" ^ m));
  (match
     pipe_command reg (Json.Object [ ("op", Json.String "signal") ])
   with
   | Ok () -> out_raw "pipe.command.local" "ok"
   | Error (`Request m) -> out "pipe.command.local" ("request:" ^ m)
   | Error (`Unavailable m) ->
       out "pipe.command.local" ("unavailable:" ^ m));
  (* info conversions *)
  let process =
    match Json.parse (process_json ~status:"exited" ()) with
    | Ok j -> j
    | Error _ -> failwith "parse process"
  in
  out_json "pipe.info_of_process" (info_of_process process);
  out_json "pipe.pipe_info_of_process" (pipe_info_of_process process);
  out_json "pipe.info_of_empty" (info_of_process Json.Null);
  out_json "pipe.pipe_info_of_empty" (pipe_info_of_process Json.Null);
  List.iteri
    (fun i id ->
      out_opt_int (Printf.sprintf "pipe.parse_numeric_id[%d]" i)
        (parse_numeric_id id))
    [
      "pty_persistent_1"; "pty_persistent_0"; "pty_persistent_";
      "pty_persistent_12x"; "pty_persistent_-3"; "other_1";
      "pty_persistent_007";
    ]

let make_daemon_state () : daemon_state =
  {
    registry = make_local ~on_event ();
    directory = root ^ "/daemonstate";
    socket_path = root ^ "/daemonstate/socket";
    instance_id = "instS";
    token = "tokS";
    next_id = 1;
    owner = None;
    ticket = None;
    stopping = false;
    waiters = ref [];
    state_mutex = Mutex.create ();
  }

let handle state request =
  let a, b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  let reply, keep_open =
    daemon_handle state a (Mutex.create ()) request
  in
  Unix.close a;
  Unix.close b;
  (reply, keep_open)

let out_handle name state request =
  let reply, keep_open = handle state request in
  (match reply with
   | Some json -> out_json name json
   | None -> out_raw name "none");
  out_bool (name ^ ".keep_open") keep_open

let req fields = Json.Object fields
let op_req op fields = req (("op", Json.String op) :: fields)

let section_daemon_server () =
  stub_set_next_pid 940001;
  mkdir_p (root ^ "/daemonstate");
  let state = make_daemon_state () in
  let reply, _ = handle state (op_req "ping" []) in
  (match reply with
   | Some json ->
       out_opt "srv.ping.type" (jstr json "type");
       out_opt "srv.ping.instance" (jstr json "instance_id");
       out_bool "srv.ping.pid_positive"
         (Option.value (jint json "pid") ~default:0 > 0);
       out_opt_int "srv.ping.protocol" (jint json "protocol")
   | None -> out_raw "srv.ping" "none");
  out_handle "srv.list.empty" state
    (op_req "list" [ ("mode", Json.String "pty") ]);
  out_handle "srv.get.missing" state
    (op_req "get" [ ("id", Json.Number "5") ]);
  out_handle "srv.create_pty" state
    (op_req "create_pty"
       [
         ("program", Json.String "/bin/sh");
         ("args", Json.Array [ Json.String "-l" ]);
         ("cwd", Json.String root);
         ("title", Json.String "Srv Shell");
         ("group_id", Json.String "sessS");
         ("env", Json.Object [ ("A", Json.String "1") ]);
         ("cols", Json.Number "90");
         ("rows", Json.Number "25");
       ]);
  drain_log "srv.log1";
  drain_spawn_log "srv.spawn1";
  out_handle "srv.create_pty.bad_cwd" state
    (op_req "create_pty"
       [ ("cwd", Json.String "/nonexistent-dir-xyz") ]);
  out_handle "srv.list.pty" state
    (op_req "list" [ ("mode", Json.String "pty") ]);
  out_handle "srv.list.pipe" state
    (op_req "list" [ ("mode", Json.String "pipe") ]);
  out_handle "srv.list.other" state
    (op_req "list" [ ("mode", Json.String "other") ]);
  out_handle "srv.get" state (op_req "get" [ ("id", Json.Number "1") ]);
  stub_feed 940001 "srv hello\nsecond";
  out_handle "srv.snapshot" state
    (op_req "snapshot" [ ("id", Json.Number "1") ]);
  out_handle "srv.read_rows" state
    (op_req "read_rows"
       [ ("id", Json.Number "1"); ("rows", Json.Number "3") ]);
  out_handle "srv.read_rows.default" state
    (op_req "read_rows" [ ("id", Json.Number "1") ]);
  out_handle "srv.resize" state
    (op_req "resize"
       [
         ("id", Json.Number "1");
         ("cols", Json.Number "100");
         ("rows", Json.Number "30");
       ]);
  drain_resize_log "srv.resize_log";
  out_handle "srv.rename" state
    (op_req "rename"
       [ ("id", Json.Number "1"); ("title", Json.String "Renamed Srv") ]);
  drain_log "srv.log2";
  out_handle "srv.rename.empty" state
    (op_req "rename"
       [ ("id", Json.Number "1"); ("title", Json.String "") ]);
  drain_log "srv.log3";
  out_handle "srv.rename.missing" state
    (op_req "rename"
       [ ("id", Json.Number "99"); ("title", Json.String "x") ]);
  out_handle "srv.create_pipe.relative" state
    (op_req "create_pipe" [ ("cwd", Json.String "relative") ]);
  out_handle "srv.create_pipe.not_found" state
    (op_req "create_pipe"
       [
         ("program", Json.String "ghost-tool");
         ("cwd", Json.String root);
         ("output_path", Json.String (root ^ "/srv-pipe.log"));
       ]);
  (* hand-built pipe for pipe ops *)
  let output_path = root ^ "/srv-manual-pipe.log" in
  write_file output_path "one\ntwo\n";
  let pipe : pipe_process =
    {
      pipe_id = 31;
      pipe_pid = Some 987655;
      pipe_command = [ "mytool" ];
      pipe_cwd = root;
      group_id = "sessS";
      lifecycle = "running";
      pipe_exit_code = None;
      pipe_signal = None;
      fail_message = None;
      output_tail = 0;
      output_path;
      output_lines = 0;
      output_error = None;
      metadata = Json.Object [];
      pipe_started_at = 222;
      pipe_exited_at = None;
      counted_offset = 0;
    }
  in
  state.registry.pipes <- [ pipe ];
  out_handle "srv.get.pipe" state
    (op_req "get" [ ("id", Json.Number "31") ]);
  out_handle "srv.wait.exited" state
    (op_req "wait" [ ("id", Json.Number "31") ]);
  out_handle "srv.signal" state
    (op_req "signal"
       [ ("id", Json.Number "31"); ("signal", Json.String "SIGTERM") ]);
  out_handle "srv.signal.bad" state
    (op_req "signal"
       [ ("id", Json.Number "31"); ("signal", Json.String "SIGHUP") ]);
  out_handle "srv.set_metadata" state
    (op_req "set_metadata"
       [
         ("id", Json.Number "31");
         ("metadata", Json.Object [ ("m", Json.Number "1") ]);
       ]);
  out_handle "srv.set_metadata.not_object" state
    (op_req "set_metadata"
       [ ("id", Json.Number "31"); ("metadata", Json.String "x") ]);
  out_handle "srv.get.pipe2" state
    (op_req "get" [ ("id", Json.Number "31") ]);
  (* wait on a running pipe registers a waiter; terminate wakes it *)
  let pipe2 =
    { pipe with
      pipe_id = 32;
      pipe_pid = None;
      lifecycle = "running";
      counted_offset = 0;
      output_lines = 0;
      output_tail = 0;
      pipe_exited_at = None;
    }
  in
  state.registry.pipes <- pipe :: [ pipe2 ];
  let waiter_a, waiter_b =
    Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0
  in
  let reply, keep_open =
    daemon_handle state waiter_a (Mutex.create ())
      (op_req "wait" [ ("id", Json.Number "32") ])
  in
  out_bool "srv.wait.running.reply_none" (reply = None);
  out_bool "srv.wait.running.keep_open" keep_open;
  out_handle "srv.terminate.pipe" state
    (op_req "terminate" [ ("id", Json.Number "32") ]);
  (match read_frame waiter_b with
   | Some payload -> out "srv.wait.terminated_reply" payload
   | None -> out_raw "srv.wait.terminated_reply" "none");
  Unix.close waiter_a;
  Unix.close waiter_b;
  out_handle "srv.terminate.missing" state
    (op_req "terminate" [ ("id", Json.Number "99") ]);
  (* subscribe: attached reply + event frames on the connection *)
  let sub_a, sub_b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  let reply, keep_open =
    daemon_handle state sub_a (Mutex.create ())
      (op_req "subscribe"
         [
           ("id", Json.Number "1");
           ("offset", Json.Number "0");
           ("attachment_id", Json.String "sub1");
           ("role", Json.String "controller");
           ("takeover", Json.Bool false);
         ])
  in
  out_bool "srv.subscribe.reply_none" (reply = None);
  out_bool "srv.subscribe.keep_open" keep_open;
  (match read_frame sub_b with
   | Some payload -> out "srv.subscribe.attached"
         (match Json.parse payload with
          | Ok json -> Json.to_string (scrub json)
          | Error _ -> payload)
   | None -> out_raw "srv.subscribe.attached" "none");
  stub_feed 940001 "live output";
  poll_local state.registry;
  (match read_frame sub_b with
   | Some payload -> out "srv.subscribe.output_frame" payload
   | None -> out_raw "srv.subscribe.output_frame" "none");
  ignore
    (resize_local state.registry "pty_persistent_1" ~cols:101 ~rows:31
       ~attachment_id:None);
  (match read_frame sub_b with
   | Some payload -> out "srv.subscribe.resized_frame" payload
   | None -> out_raw "srv.subscribe.resized_frame" "none");
  drain_log "srv.log4";
  Unix.close sub_b;
  Thread.delay 0.3;
  (* prepare_handoff owner checks *)
  out_handle "srv.prepare_handoff.not_owner" state
    (op_req "prepare_handoff" []);
  let owner_a, owner_b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  state.owner <- Some owner_a;
  let reply, _ = handle state (op_req "prepare_handoff" []) in
  ignore owner_b;
  (* handle() used its own fd, so still not the owner *)
  (match reply with
   | Some json -> out_json "srv.prepare_handoff.other_fd" json
   | None -> out_raw "srv.prepare_handoff.other_fd" "none");
  let reply, _ =
    daemon_handle state owner_a (Mutex.create ())
      (op_req "prepare_handoff" [])
  in
  (match reply with
   | Some json ->
       out_opt "srv.prepare_handoff.type" (jstr json "type");
       out_bool "srv.prepare_handoff.ticket_shape"
         (hex_shape (Option.value (jstr json "ticket") ~default:""));
       out_bool "srv.prepare_handoff.expires_future"
         (Option.value (jint json "expires_at") ~default:0
          > Pty.now_ms ())
   | None -> out_raw "srv.prepare_handoff" "none");
  Unix.close owner_a;
  Unix.close owner_b;
  state.owner <- None;
  out_handle "srv.unsupported" state (op_req "frobnicate" []);
  out_handle "srv.terminate.terminal" state
    (op_req "terminate" [ ("id", Json.Number "1") ]);
  drain_log "srv.log5";
  (* daemon_stop already-stopping arm *)
  state.stopping <- true;
  daemon_stop state;
  out_raw "srv.daemon_stop.already" "returned";
  (* env_of_json / strings_of_json *)
  out "srv.env_of_json"
    (String.concat ","
       (List.map
          (fun (k, v) -> k ^ "=" ^ v)
          (env_of_json
             (Some
                (Json.Object
                   [
                     ("A", Json.String "1");
                     ("B", Json.Number "2");
                     ("C", Json.String "3");
                   ])))));
  out "srv.env_of_json.none"
    (String.concat "," (List.map fst (env_of_json None)));
  out "srv.strings_of_json"
    (String.concat ","
       (strings_of_json
          (Some
             (Json.Array
                [ Json.String "a"; Json.Number "1"; Json.String "b" ]))));
  out_int "srv.daemon_main.no_args" (daemon_main []);
  out_int "srv.daemon_main.partial"
    (daemon_main [ "daemon"; "--runtime-dir"; root ])

let section_serve_connection () =
  let state = make_daemon_state () in
  let run_conn name frames =
    let a, b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
    List.iter (fun payload -> write_all b (encode_frame payload)) frames;
    Unix.shutdown b Unix.SHUTDOWN_SEND;
    daemon_serve_connection state a;
    let rec drain acc =
      match read_frame b with
      | Some payload -> drain (acc @ [ payload ])
      | None -> acc
    in
    let replies = drain [] in
    List.iteri
      (fun i reply ->
        out (Printf.sprintf "%s.reply[%d]" name i)
          (match Json.parse reply with
           | Ok (Json.Object fields) ->
               Json.to_string
                 (scrub
                    (Json.Object
                       (List.map
                          (fun (k, v) ->
                            if k = "pid" then (k, Json.Number "0")
                            else if k = "ticket" then
                              (k, Json.String "<ticket>")
                            else if k = "expires_at" then
                              (k, Json.Number "0")
                            else (k, v))
                          fields)))
           | _ -> reply))
      replies;
    out_int (name ^ ".replies") (List.length replies);
    Unix.close b
  in
  let envelope request =
    Json.to_string
      (Json.Object
         [ ("token", Json.String "tokS"); ("request", request) ])
  in
  run_conn "conn.bad_token"
    [
      Json.to_string
        (Json.Object
           [
             ("token", Json.String "wrong");
             ("request", op_req "ping" []);
           ]);
    ];
  run_conn "conn.no_request"
    [ Json.to_string (Json.Object [ ("token", Json.String "tokS") ]) ];
  run_conn "conn.ping" [ envelope (op_req "ping" []) ];
  run_conn "conn.own_wrong_instance"
    [
      envelope
        (op_req "own" [ ("instance_id", Json.String "other") ]);
    ];
  (* own + prepare_handoff + close: ticket outstanding, so the
     daemon waits instead of stopping *)
  run_conn "conn.own_handoff"
    [
      envelope (op_req "own" [ ("instance_id", Json.String "instS") ]);
      envelope (op_req "prepare_handoff" []);
    ];
  out_bool "conn.owner_cleared" (state.owner = None);
  out_bool "conn.ticket_outstanding" (state.ticket <> None);
  (* second owner without ticket is rejected while ticket waits:
     owner is None here, so claim succeeds and clears ticket *)
  run_conn "conn.own_again"
    [
      envelope (op_req "own" [ ("instance_id", Json.String "instS") ]);
      envelope (op_req "prepare_handoff" []);
    ];
  out_bool "conn.ticket_outstanding2" (state.ticket <> None)

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  rm_rf root;
  mkdir_p root;
  section_pure ();
  section_ticket ();
  section_ordinary ();
  section_ordinary_eviction ();
  section_persistent_local ();
  section_wire ();
  section_one_shot ();
  section_discover ();
  section_daemon_registry ();
  section_transport ();
  section_daemon_attach ();
  section_pipe_daemon ();
  section_make_handoff ();
  section_pipe_local ();
  section_daemon_server ();
  section_serve_connection ();
  Printf.printf "done\n%!"
