(* cxu web backend process (user 2027-01-01: cxu front-end
   and back-end both live in the cxu plugin package; the
   core stays clean). This executable is the plugin's own
   loopback HTTP + WS server:

   - binds 127.0.0.1 on an ephemeral port and registers
     itself in <config>/plugin-web/cxu.json (0600) for the
     core's generic reverse proxy (prefixes /cxu-web,
     gated /api/, ws /cxu-web/ws + /ws, root redirect,
     token exchange, credential shape);
   - serves the copied front-end shell + /cxu-web/api/*
     (Web_backend) and the root-path adapter (Web_api)
     itself;
   - reaches host-owned APIs over HTTP dispatch
     (Web_host), events over the host SSE endpoint;
   - only answers requests carrying the registration
     secret the core proxy injects (x-plugin-web-secret),
     so direct loopback callers cannot bypass serve auth;
   - exits when the state file turns off or the parent
     terminal that asked for it dies (PLUGIN_WEB_PARENT_PID,
     same lifecycle rule as the managed serve). *)

let write_all fd text =
  let bytes = Bytes.of_string text in
  let rec go offset =
    if offset < Bytes.length bytes then
      let n = Unix.write fd bytes offset (Bytes.length bytes - offset) in
      go (offset + n)
  in
  go 0

type request = {
  method_ : string;
  path : string;
  query : (string * string) list;
  headers : (string * string) list;
  body : string;
}

let percent_decode s =
  let buf = Buffer.create (String.length s) in
  let hex c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> -1
  in
  let rec go i =
    if i < String.length s then
      if s.[i] = '%' && i + 2 < String.length s then
        let hi = hex s.[i + 1] and lo = hex s.[i + 2] in
        if hi >= 0 && lo >= 0 then begin
          Buffer.add_char buf (Char.chr ((hi * 16) + lo));
          go (i + 3)
        end
        else begin
          Buffer.add_char buf s.[i];
          go (i + 1)
        end
      else if s.[i] = '+' then begin
        Buffer.add_char buf ' ';
        go (i + 1)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let parse_query qs =
  if qs = "" then []
  else
    String.split_on_char '&' qs
    |> List.filter (fun part -> part <> "")
    |> List.map (fun part ->
           match String.index_opt part '=' with
           | Some i ->
               ( percent_decode (String.sub part 0 i),
                 percent_decode
                   (String.sub part (i + 1)
                      (String.length part - i - 1)) )
           | None -> (percent_decode part, ""))

let read_request fd =
  let reader : Web_host.reader = { fd; pending = "" } in
  let head = Web_host.reader_until reader "\r\n\r\n" in
  match String.split_on_char '\n' head with
  | [] -> None
  | request_line :: lines -> (
      let parts =
        String.split_on_char ' ' (String.trim request_line)
        |> List.filter (fun part -> part <> "")
      in
      match parts with
      | method_ :: target :: _ ->
          let headers =
            List.filter_map
              (fun line ->
                let line = String.trim line in
                match String.index_opt line ':' with
                | Some i ->
                    Some
                      ( String.lowercase_ascii
                          (String.trim (String.sub line 0 i)),
                        String.trim
                          (String.sub line (i + 1)
                             (String.length line - i - 1)) )
                | None -> None)
              lines
          in
          (match List.assoc_opt "expect" headers with
           | Some value
             when String.lowercase_ascii value = "100-continue" ->
               write_all fd "HTTP/1.1 100 Continue\r\n\r\n"
           | _ -> ());
          let body =
            match
              Option.bind (List.assoc_opt "content-length" headers)
                int_of_string_opt
            with
            | Some count when count > 0 ->
                Web_host.reader_exact reader count
            | _ -> ""
          in
          let path, query =
            match String.index_opt target '?' with
            | Some i ->
                ( String.sub target 0 i,
                  parse_query
                    (String.sub target (i + 1)
                       (String.length target - i - 1)) )
            | None -> (target, [])
          in
          Some { method_; path; query; headers; body }
      | _ -> None)

let respond fd ~status ~headers ~body =
  let reason =
    match status with
    | 200 -> "OK"
    | 201 -> "Created"
    | 204 -> "No Content"
    | 302 -> "Found"
    | 400 -> "Bad Request"
    | 401 -> "Unauthorized"
    | 403 -> "Forbidden"
    | 404 -> "Not Found"
    | 500 -> "Internal Server Error"
    | _ -> "Status"
  in
  let head =
    Printf.sprintf "HTTP/1.1 %d %s\r\n" status reason
    ^ String.concat ""
        (List.map
           (fun (name, value) -> name ^ ": " ^ value ^ "\r\n")
           headers)
    ^ Printf.sprintf "Content-Length: %d\r\nConnection: close\r\n\r\n"
        (String.length body)
  in
  write_all fd head;
  if body <> "" then write_all fd body

let secret_ok request =
  match List.assoc_opt "x-plugin-web-secret" request.headers with
  | Some value -> Web_backend.ct_equal value Web_host.secret
  | None -> false

(* --- WS connections + host event fan-out --- *)

type ws_conn = {
  state : Web_api.conn_state;
  send : Json.t -> unit;
  alive : bool ref;
}

let ws_conns : ws_conn list ref = ref []
let ws_lock = Mutex.create ()

let register_ws conn =
  Mutex.lock ws_lock;
  ws_conns := conn :: !ws_conns;
  Mutex.unlock ws_lock

let unregister_ws conn =
  conn.alive := false;
  Mutex.lock ws_lock;
  ws_conns := List.filter (fun other -> other != conn) !ws_conns;
  Mutex.unlock ws_lock

let fanout_event event =
  Mutex.lock ws_lock;
  let conns = !ws_conns in
  Mutex.unlock ws_lock;
  List.iter
    (fun conn ->
      if !(conn.alive) then
        try
          List.iter conn.send (Web_api.translate_event conn.state event)
        with _ -> ())
    conns

let handle_ws fd request =
  match List.assoc_opt "sec-websocket-key" request.headers with
  | None -> respond fd ~status:400 ~headers:[] ~body:""
  | Some key ->
      write_all fd (Web_ws.handshake_response key);
      let state = Web_api.make_conn_state () in
      let alive = ref true in
      let send_lock = Mutex.create () in
      let send envelope =
        Mutex.lock send_lock;
        (try
           write_all fd
             (Web_ws.text_frame (Json.to_string envelope))
         with _ -> alive := false);
        Mutex.unlock send_lock
      in
      let conn = { state; send; alive } in
      register_ws conn;
      send (Web_api.engine_status_envelope ());
      let parser = Web_ws.make_parser () in
      let fragment = ref "" in
      let chunk = Bytes.create 65536 in
      let rec loop () =
        if not !alive then ()
        else
          let readable, _, _ =
            try Unix.select [ fd ] [] [] 5.
            with Unix.Unix_error (Unix.EINTR, _, _) -> ([], [], [])
          in
          let now = Unix.gettimeofday () in
          if now -. state.Web_api.last_heartbeat >= 15. then begin
            state.Web_api.last_heartbeat <- now;
            send (Web_api.heartbeat_envelope state)
          end;
          (match readable with
           | [] -> loop ()
           | _ -> (
               match Unix.read fd chunk 0 (Bytes.length chunk) with
               | 0 -> ()
               | n -> (
                   match
                     Web_ws.feed parser
                       (Bytes.sub_string chunk 0 n)
                   with
                   | Web_ws.Protocol_error _ ->
                       (try
                          write_all fd (Web_ws.close_frame 1002)
                        with _ -> ())
                   | Web_ws.Frames frames ->
                       let closed = ref false in
                       List.iter
                         (fun frame ->
                           match frame.Web_ws.opcode with
                           | Web_ws.Ping ->
                               Mutex.lock send_lock;
                               (try
                                  write_all fd
                                    (Web_ws.pong_frame
                                       frame.Web_ws.payload)
                                with _ -> alive := false);
                               Mutex.unlock send_lock
                           | Web_ws.Close -> closed := true
                           | Web_ws.Text | Web_ws.Binary
                           | Web_ws.Continuation ->
                               fragment :=
                                 !fragment ^ frame.Web_ws.payload;
                               if frame.Web_ws.fin then begin
                                 let text = !fragment in
                                 fragment := "";
                                 (try
                                    Web_api.handle_ws_message
                                      Web_host.dispatch state ~send
                                      text
                                  with _ -> ())
                               end
                           | _ -> ())
                         frames;
                       if not !closed then loop ())
               | exception _ -> ()))
      in
      (try loop () with _ -> ());
      unregister_ws conn

let handle_http fd request =
  Web_host.set_host_port
    (Option.bind
       (List.assoc_opt "x-plugin-web-host-port" request.headers)
       int_of_string_opt);
  if not (secret_ok request) then
    respond fd ~status:403 ~headers:[] ~body:""
  else if
    request.path = "/cxu-web/ws" || request.path = "/ws"
  then
    if
      Web_api.credential_ok ~headers:request.headers
        ~query:request.query
    then handle_ws fd request
    else respond fd ~status:401 ~headers:[] ~body:""
  else if
    request.path = "/cxu-web"
    || (String.length request.path > 8
       && String.sub request.path 0 9 = "/cxu-web/")
  then
    match
      Web_backend.handle ~method_:request.method_ ~path:request.path
        ~query:request.query ~body:request.body
    with
    | Some (status, content_type, body) ->
        respond fd ~status
          ~headers:[ ("content-type", content_type) ]
          ~body
    | None -> respond fd ~status:404 ~headers:[] ~body:""
  else if
    String.length request.path >= 5
    && String.sub request.path 0 5 = "/api/"
  then
    if
      Web_api.is_cxu_http_path ~method_:request.method_
        ~path:request.path
    then
      match
        Web_api.handle_raw ~method_:request.method_
          ~path:request.path ~body:request.body
      with
      | Some (status, content_type, body) ->
          respond fd ~status
            ~headers:[ ("content-type", content_type) ]
            ~body
      | None -> (
          match
            Web_api.handle_http Web_host.dispatch
          ~headers:request.headers
          ~method_:request.method_ ~path:request.path
          ~query:request.query ~body:request.body
      with
      | Some (status, json) ->
          respond fd ~status
            ~headers:[ ("content-type", "application/json") ]
            ~body:(Json.to_string json)
          | None -> respond fd ~status:404 ~headers:[] ~body:"")
    else
      (* not a cxu path: core resumes native routing *)
      respond fd ~status:404
        ~headers:[ ("x-plugin-web-fallthrough", "1") ]
        ~body:""
  else
    respond fd ~status:404
      ~headers:[ ("x-plugin-web-fallthrough", "1") ]
      ~body:""

(* --- registration + lifecycle --- *)

let registry_path () =
  Filename.concat
    (Filename.concat (Web_host.config_dir ()) "plugin-web")
    "cxu.json"

let write_registry port =
  let dir = Filename.dirname (registry_path ()) in
  (try Unix.mkdir (Web_host.config_dir ()) 0o755 with _ -> ());
  (try Unix.mkdir dir 0o755 with _ -> ());
  let json =
    Json.Object
      [
        ("id", Json.String "cxu");
        ("upstreamPort", Json.Number (string_of_int port));
        ("pid", Json.Number (string_of_int (Unix.getpid ())));
        ("secret", Json.String Web_host.secret);
        ("prefixes", Json.Array [ Json.String "/cxu-web" ]);
        ( "authPrefixes",
          Json.Array [ Json.String "/cxu-web/api/" ] );
        ("gatedPrefixes", Json.Array [ Json.String "/api/" ]);
        ( "wsPaths",
          Json.Array
            [ Json.String "/cxu-web/ws"; Json.String "/ws" ] );
        ("rootRedirect", Json.String "/cxu-web");
        ( "credential",
          Json.Object
            [
              ("header", Json.String "x-codex-ui-token");
              ("cookie", Json.String "cxu_web_token");
              ("query", Json.String "token");
              ("stateFile", Json.String "cxu-web.json");
            ] );
        ( "tokenExchange",
          Json.Object
            [
              ("path", Json.String "/cxu-web");
              ("query", Json.String "token");
              ("cookie", Json.String "cxu_web_token");
            ] );
      ]
  in
  let oc = open_out_bin (registry_path ()) in
  output_string oc (Json.to_string json);
  close_out oc;
  (try Unix.chmod (registry_path ()) 0o600 with _ -> ())

let remove_registry () =
  (* only remove our own registration *)
  try
    let ic = open_in_bin (registry_path ()) in
    let len = in_channel_length ic in
    let buf = Bytes.create len in
    really_input ic buf 0 len;
    close_in ic;
    match Json.parse (Bytes.to_string buf) with
    | Ok json
      when Option.bind (Json.find "pid" json) Json.as_int
           = Some (Unix.getpid ()) ->
        Sys.remove (registry_path ())
    | _ -> ()
  with _ -> ()

let parent_pid =
  match Sys.getenv_opt "PLUGIN_WEB_PARENT_PID" with
  | Some text -> int_of_string_opt text
  | None -> None

let watchdog () =
  let rec loop () =
    Unix.sleepf 2.;
    let parent_gone =
      match parent_pid with
      | Some pid when Sys.os_type <> "Win32" -> (
          try
            Unix.kill pid 0;
            false
          with Unix.Unix_error (Unix.ESRCH, _, _) -> true
          | _ -> false)
      | _ -> false
    in
    if parent_gone then begin
      remove_registry ();
      exit 0
    end;
    if not (Web_backend.enabled ()) then begin
      (* state turned off without the launcher: leave the
         disabled tombstone so owned prefixes stay 404 *)
      (try
         let oc = open_out_bin (registry_path ()) in
         output_string oc
           (Json.to_string
              (Json.Object
                 [
                   ("id", Json.String "cxu");
                   ("enabled", Json.Bool false);
                   ("upstreamPort", Json.Number "0");
                   ( "pid",
                     Json.Number (string_of_int (Unix.getpid ())) );
                   ("secret", Json.String "");
                   ( "prefixes",
                     Json.Array [ Json.String "/cxu-web" ] );
                 ]));
         close_out oc;
         (try Unix.chmod (registry_path ()) 0o600 with _ -> ())
       with _ -> ());
      exit 0
    end;
    loop ()
  in
  loop ()

let () =
  (* entry token must exist before the core can bounce a
     loopback browser through the exchange *)
  ignore (Web_backend.ensure_token ());
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt sock Unix.SO_REUSEADDR true;
  Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen sock 128;
  let port =
    match Unix.getsockname sock with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> 0
  in
  write_registry port;
  (* persistent Command Center schedules re-arm at boot
     (original TaskScheduler.start) *)
  Web_api.start_schedules Web_host.dispatch;
  ignore (Thread.create watchdog ());
  let stop = ref false in
  ignore
    (Thread.create
       (fun () -> Web_host.event_loop ~stop fanout_event)
       ());
  Printf.eprintf "cxu web backend listening on 127.0.0.1:%d\n%!" port;
  while true do
    let client, _ = Unix.accept ~cloexec:true sock in
    ignore
      (Thread.create
         (fun () ->
           (try
              Unix.setsockopt_float client Unix.SO_RCVTIMEO 300.;
              match read_request client with
              | Some request -> handle_http client request
              | None -> ()
            with _ -> ());
           (try Unix.close client with _ -> ()))
         ())
  done
