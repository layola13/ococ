(* cxu web backend -> host bridge (user 2027-01-01: cxu
   front-end AND back-end live in the cxu plugin package;
   the core stays clean). This process is the plugin's own
   loopback HTTP/WS server; everything host-owned (session /
   model / agent / fs / pty / event / config APIs, token
   prices, host metrics) is reached over HTTP through the
   generic plugin-web dispatch: requests carry the
   registration secret in x-plugin-web-dispatch, the host
   skips its proxy for them (no loop) and counts them as
   authorized. The host port arrives via PLUGIN_WEB_HOST_PORT
   at spawn and is refreshed from x-plugin-web-host-port on
   every proxied request, so a manually started serve on a
   different port still works once the browser hits it.
   Events come from the host SSE endpoint GET /api/event
   over the same dispatch channel. *)

let config_dir () =
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None -> (
          match env "HOME" with
          | Some home ->
              Filename.concat (Filename.concat home ".config") "opencode"
          | None -> ".config/opencode"))

let fresh_secret () =
  let hex = "0123456789abcdef" in
  try
    let ic = open_in_bin "/dev/urandom" in
    let buf = Bytes.create 24 in
    really_input ic buf 0 24;
    close_in ic;
    String.init 48 (fun i ->
        let byte = Char.code (Bytes.get buf (i / 2)) in
        hex.[if i mod 2 = 0 then byte lsr 4 else byte land 15])
  with _ ->
    let state = Random.State.make_self_init () in
    String.init 48 (fun _ -> hex.[Random.State.int state 16])

let secret =
  match Sys.getenv_opt "PLUGIN_WEB_SECRET" with
  | Some value when String.length value >= 16 -> value
  | _ -> fresh_secret ()

let host_port_ref =
  ref
    (match Sys.getenv_opt "PLUGIN_WEB_HOST_PORT" with
     | Some text -> int_of_string_opt text
     | None -> None)

let set_host_port port =
  match port with
  | Some port when port >= 1 && port <= 65535 ->
      host_port_ref := Some port
  | _ -> ()

let host_port () = !host_port_ref

(* --- minimal HTTP client (loopback only) --- *)

let percent_encode text =
  let buf = Buffer.create (String.length text) in
  String.iter
    (fun c ->
      match c with
      | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.'
      | '~' ->
          Buffer.add_char buf c
      | _ -> Printf.bprintf buf "%%%02X" (Char.code c))
    text;
  Buffer.contents buf

let target_of ~path ~query =
  match query with
  | [] -> path
  | _ ->
      path ^ "?"
      ^ String.concat "&"
          (List.map
             (fun (k, v) -> percent_encode k ^ "=" ^ percent_encode v)
             query)

let write_all fd text =
  let bytes = Bytes.of_string text in
  let rec go offset =
    if offset < Bytes.length bytes then
      let n = Unix.write fd bytes offset (Bytes.length bytes - offset) in
      go (offset + n)
  in
  go 0

let connect ?(recv_timeout_s = 600.) port =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  try
    Unix.setsockopt_float sock Unix.SO_RCVTIMEO recv_timeout_s;
    Unix.setsockopt_float sock Unix.SO_SNDTIMEO 60.;
    Unix.connect sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
    Some sock
  with _ ->
    (try Unix.close sock with _ -> ());
    None

(* Buffered reader over a socket: head/body/SSE share it. *)
type reader = { fd : Unix.file_descr; mutable pending : string }

let reader_fill reader =
  let chunk = Bytes.create 65536 in
  let n = Unix.read reader.fd chunk 0 (Bytes.length chunk) in
  if n = 0 then raise End_of_file;
  reader.pending <- reader.pending ^ Bytes.sub_string chunk 0 n

let reader_until reader marker =
  let marker_len = String.length marker in
  let rec go () =
    let text = reader.pending in
    let rec scan i =
      if i + marker_len > String.length text then None
      else if String.sub text i marker_len = marker then Some i
      else scan (i + 1)
    in
    match scan 0 with
    | Some i ->
        let head = String.sub text 0 i in
        reader.pending <-
          String.sub text (i + marker_len)
            (String.length text - i - marker_len);
        head
    | None ->
        reader_fill reader;
        go ()
  in
  go ()

let reader_exact reader count =
  while String.length reader.pending < count do
    reader_fill reader
  done;
  let text = String.sub reader.pending 0 count in
  reader.pending <-
    String.sub reader.pending count
      (String.length reader.pending - count);
  text

let reader_line reader = reader_until reader "\n"

let parse_head head =
  match String.split_on_char '\n' head with
  | [] -> None
  | status_line :: lines ->
      let status =
        match
          String.split_on_char ' ' (String.trim status_line)
          |> List.filter (fun part -> part <> "")
        with
        | _ :: code :: _ -> int_of_string_opt code
        | _ -> None
      in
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
      Option.map (fun status -> (status, headers)) status

let read_body reader headers =
  match List.assoc_opt "transfer-encoding" headers with
  | Some encoding when String.lowercase_ascii encoding = "chunked" ->
      let buf = Buffer.create 4096 in
      let rec go () =
        let size_text = String.trim (reader_line reader) in
        let size =
          match String.index_opt size_text ';' with
          | Some i -> String.sub size_text 0 i
          | None -> size_text
        in
        match int_of_string_opt ("0x" ^ size) with
        | Some 0 ->
            (* trailer lines end with a blank line *)
            let rec trailers () =
              let line = String.trim (reader_line reader) in
              if line <> "" then trailers ()
            in
            (try trailers () with End_of_file -> ());
            Buffer.contents buf
        | Some size when size > 0 ->
            Buffer.add_string buf (reader_exact reader size);
            ignore (reader_exact reader 2);
            go ()
        | _ -> Buffer.contents buf
      in
      go ()
  | _ -> (
      match
        Option.bind (List.assoc_opt "content-length" headers)
          int_of_string_opt
      with
      | Some count -> reader_exact reader count
      | None ->
          let buf = Buffer.create 4096 in
          Buffer.add_string buf reader.pending;
          reader.pending <- "";
          (try
             while true do
               reader_fill reader;
               Buffer.add_string buf reader.pending;
               reader.pending <- ""
             done
           with End_of_file -> ());
          Buffer.contents buf)

(* One dispatch round-trip to the host. None = no host port
   known yet, host down, or an unparseable answer; callers
   surface that as an adapter error, never fake data. *)
(* Test seam: unit tests stand in for the host generic
   queries (token prices etc.) without a live serve. *)
let dispatch_override :
    (method_:string ->
     path:string ->
     query:(string * string) list ->
     body:string ->
     (int * Json.t) option)
    option
    ref =
  ref None

(* [recv_timeout_s] bounds the wait for the host answer;
   the default suits turn-length /api calls, while notice
   style queries (session refresh on terminal exit) use
   [dispatch_bounded] so a hung host cannot stall them. *)
let dispatch_impl ~recv_timeout_s ~method_ ~path ~query ~body =
  match !dispatch_override with
  | Some override -> override ~method_ ~path ~query ~body
  | None -> (
  match host_port () with
  | None -> None
  | Some port -> (
      match connect ~recv_timeout_s port with
      | None -> None
      | Some sock -> (
          try
            let head =
              Printf.sprintf
                "%s %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\
                 x-plugin-web-dispatch: %s\r\n"
                method_
                (target_of ~path ~query)
                port secret
              ^ (if body <> "" then
                   "Content-Type: application/json\r\n"
                 else "")
              ^ Printf.sprintf
                  "Content-Length: %d\r\nConnection: close\r\n\r\n"
                  (String.length body)
            in
            write_all sock head;
            if body <> "" then write_all sock body;
            let reader = { fd = sock; pending = "" } in
            let head_text = reader_until reader "\r\n\r\n" in
            let result =
              match parse_head head_text with
              | None -> None
              | Some (status, headers) ->
                  let text = read_body reader headers in
                  let json =
                    match Json.parse text with
                    | Ok json -> json
                    | Error _ -> Json.Null
                  in
                  Some (status, json)
            in
            (try Unix.close sock with _ -> ());
            result
          with _ ->
            (try Unix.close sock with _ -> ());
            None)))

let dispatch ~method_ ~path ~query ~body =
  dispatch_impl ~recv_timeout_s:600. ~method_ ~path ~query ~body

let dispatch_bounded ~recv_timeout_s ~method_ ~path ~query ~body =
  dispatch_impl ~recv_timeout_s ~method_ ~path ~query ~body

let query_json path =
  match dispatch ~method_:"GET" ~path ~query:[] ~body:"" with
  | Some (200, json) -> Some json
  | _ -> None

(* --- generic host queries --- *)

type host_metrics = {
  timestamp_ms : float;
  cpu_percent : float option;
  cores : int option;
  cpu_model : string option;
  load_avg : (float * float * float) option;
  mem_total : float option;
  mem_free : float option;
  mem_used : float option;
  mem_percent : float option;
  swap_total : float option;
  swap_used : float option;
  disk_total : float option;
  disk_free : float option;
  disk_used : float option;
  disk_percent : float option;
  disk_mount : string;
  hostname : string option;
  platform : string;
  arch : string;
  uptime_sec : float option;
  app_cpu_percent : float option;
  app_rss : float option;
}

let empty_metrics =
  {
    timestamp_ms = Unix.gettimeofday () *. 1000.;
    cpu_percent = None;
    cores = None;
    cpu_model = None;
    load_avg = None;
    mem_total = None;
    mem_free = None;
    mem_used = None;
    mem_percent = None;
    swap_total = None;
    swap_used = None;
    disk_total = None;
    disk_free = None;
    disk_used = None;
    disk_percent = None;
    disk_mount = "/";
    hostname = None;
    platform = Sys.os_type;
    arch = "";
    uptime_sec = None;
    app_cpu_percent = None;
    app_rss = None;
  }

let sample_host_metrics () =
  match query_json "/__plugin-web/host-metrics" with
  | None -> { empty_metrics with timestamp_ms = Unix.gettimeofday () *. 1000. }
  | Some json ->
      let num name =
        Option.bind (Json.find name json) Json.as_float
      in
      let str name =
        match Json.find name json with
        | Some (Json.String value) -> Some value
        | _ -> None
      in
      {
        timestamp_ms =
          Option.value (num "timestampMs")
            ~default:(Unix.gettimeofday () *. 1000.);
        cpu_percent = num "cpuPercent";
        cores = Option.bind (Json.find "cores" json) Json.as_int;
        cpu_model = str "cpuModel";
        load_avg =
          (match Json.find "loadAvg" json with
           | Some (Json.Array [ a; b; c ]) -> (
               match (Json.as_float a, Json.as_float b, Json.as_float c) with
               | Some a, Some b, Some c -> Some (a, b, c)
               | _ -> None)
           | _ -> None);
        mem_total = num "memTotal";
        mem_free = num "memFree";
        mem_used = num "memUsed";
        mem_percent = num "memPercent";
        swap_total = num "swapTotal";
        swap_used = num "swapUsed";
        disk_total = num "diskTotal";
        disk_free = num "diskFree";
        disk_used = num "diskUsed";
        disk_percent = num "diskPercent";
        disk_mount = Option.value (str "diskMount") ~default:"/";
        hostname = str "hostname";
        platform = Option.value (str "platform") ~default:Sys.os_type;
        arch = Option.value (str "arch") ~default:"";
        uptime_sec = num "uptimeSec";
        app_cpu_percent = num "appCpuPercent";
        app_rss = num "appRss";
      }

let info_cache : (float * Json.t option) ref = ref (0., None)

let info () =
  let now = Unix.gettimeofday () in
  let at, cached = !info_cache in
  if now -. at < 5. && cached <> None then cached
  else
    let fresh = query_json "/__plugin-web/info" in
    info_cache := (now, fresh);
    fresh

let internal_version () =
  (* Plugin VERSION beside the executable wins (package
     truth, stale detection compares it); then the host's
     own internal version; then the spawn env. *)
  let read_trimmed path =
    try
      let ic = open_in_bin path in
      let len = in_channel_length ic in
      let buf = Bytes.create len in
      really_input ic buf 0 len;
      close_in ic;
      let text = String.trim (Bytes.to_string buf) in
      if text = "" then None else Some text
    with _ -> None
  in
  let exe_dir = Filename.dirname Sys.executable_name in
  match
    List.find_map read_trimmed
      [
        Filename.concat exe_dir "VERSION";
        Filename.concat (config_dir ()) "plugins/cxu/VERSION";
      ]
  with
  | Some version -> version
  | None -> (
      match
        Option.bind (info ()) (fun json ->
            match Json.find "internalVersion" json with
            | Some (Json.String version) -> Some version
            | _ -> None)
      with
      | Some version -> version
      | None -> (
          match Sys.getenv_opt "OCOC_INTERNAL_VERSION" with
          | Some version when version <> "" -> version
          | _ -> "0.0.0"))

let web_container () =
  match info () with
  | Some json -> Json.find "webContainer" json = Some (Json.Bool true)
  | None -> false

(* --- host event stream (SSE) --- *)

(* Subscribe to GET /api/event and hand every event JSON to
   [on_event]; reconnects with backoff until [stop] flips.
   Frames are "data: <json>\n\n" plus ": heartbeat" comment
   lines (original event endpoint shape). *)
let event_loop ~stop on_event =
  let connect_and_read () =
    match host_port () with
    | None -> Unix.sleepf 1.
    | Some port -> (
        match connect port with
        | None -> Unix.sleepf 1.
        | Some sock -> (
            try
              Unix.setsockopt_float sock Unix.SO_RCVTIMEO 60.;
              write_all sock
                (Printf.sprintf
                   "GET /api/event HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\
                    x-plugin-web-dispatch: %s\r\n\
                    Accept: text/event-stream\r\n\
                    Connection: close\r\n\r\n"
                   port secret);
              let reader = { fd = sock; pending = "" } in
              let head = reader_until reader "\r\n\r\n" in
              Printf.eprintf
                "cxu web event stream: %.3f host port %d head %s\n%!"
                (Unix.gettimeofday ()) port
                (match String.split_on_char '\n' head with
                 | first :: _ -> String.trim first
                 | [] -> "?");
              (match parse_head head with
               | Some (200, headers) ->
                   let chunked =
                     match List.assoc_opt "transfer-encoding" headers with
                     | Some encoding ->
                         String.lowercase_ascii encoding = "chunked"
                     | None -> false
                   in
                   (* Normalize chunked framing into the pending
                      buffer line by line; SSE lines never span
                      a chunk boundary in the host's writer, but
                      decode properly anyway. *)
                   let next_line =
                     if not chunked then
                       fun () -> String.trim (reader_line reader)
                     else
                       let decoded = ref "" in
                       let rec fill_line () =
                         match String.index_opt !decoded '\n' with
                         | Some i ->
                             let line = String.sub !decoded 0 i in
                             decoded :=
                               String.sub !decoded (i + 1)
                                 (String.length !decoded - i - 1);
                             String.trim line
                         | None ->
                             let size_text =
                               String.trim (reader_line reader)
                             in
                             let size =
                               match String.index_opt size_text ';' with
                               | Some i -> String.sub size_text 0 i
                               | None -> size_text
                             in
                             (match
                                int_of_string_opt ("0x" ^ size)
                              with
                              | Some size when size > 0 ->
                                  decoded :=
                                    !decoded
                                    ^ reader_exact reader size;
                                  ignore (reader_exact reader 2);
                                  fill_line ()
                              | _ -> raise End_of_file)
                       in
                       fill_line
                   in
                   let rec pump () =
                     if !stop then ()
                     else begin
                       let line = next_line () in
                       (* begin/end matters: a bare
                          [if ... then match ...; pump ()]
                          parses the sequence into the last
                          match arm, so the pump ran exactly
                          one line (server.connected) and then
                          reconnected forever, dropping every
                          live event *)
                       (if
                          String.length line > 6
                          && String.sub line 0 6 = "data: "
                        then
                          match
                            Json.parse
                              (String.sub line 6
                                 (String.length line - 6))
                          with
                          | Ok event -> on_event event
                          | Error _ -> ()
                        else if
                          String.length line > 5
                          && String.sub line 0 5 = "data:"
                        then
                          match
                            Json.parse
                              (String.trim
                                 (String.sub line 5
                                    (String.length line - 5)))
                          with
                          | Ok event -> on_event event
                          | Error _ -> ());
                       pump ()
                     end
                   in
                   pump ()
               | _ -> Unix.sleepf 1.);
              (try Unix.close sock with _ -> ())
            with exn ->
              Printf.eprintf
                "cxu web event stream dropped: %s\n%!"
                (Printexc.to_string exn);
              (try Unix.close sock with _ -> ());
              Unix.sleepf 1.))
  in
  while not !stop do
    connect_and_read ()
  done
