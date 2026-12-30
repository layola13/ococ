(* cxu-web plugin (user 2026-12-28): cxu web front-end in
   ococ, backend is ococ serve itself, no Bun/Node. This
   common part owns the state file the core /cxu-web route
   gates on, serve reuse/spawn, and URL presentation
   (web-container proxy URL via Image_web_preview detection,
   shared with the image preview layer). *)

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

let state_path () = Filename.concat (config_dir ()) "cxu-web.json"

type state = { enabled : bool; port : int; token : string option }

let load () =
  try
    let ic = open_in_bin (state_path ()) in
    let len = in_channel_length ic in
    let buf = Bytes.create len in
    really_input ic buf 0 len;
    close_in ic;
    let json =
      match Json.parse (Bytes.to_string buf) with
      | Ok json -> json
      | Error _ -> Json.Object []
    in
    { enabled =
        (match Json.find "enabled" json with
         | Some (Json.Bool b) -> b
         | _ -> false);
      port =
        (match Json.find "port" json with
         | Some value -> (
             match Json.as_int value with
             | Some port when port >= 1 && port <= 65535 -> port
             | _ -> 4096)
         | None -> 4096);
      token =
        (match Json.find "token" json with
         | Some (Json.String text) when String.length text >= 16 ->
             Some text
         | _ -> None) }
  with _ -> { enabled = false; port = 4096; token = None }

(* Entry token for the browser URL (user 2026-12-30): the
   serve this plugin spawns generates a random password into
   its log, which the browser never sees, so every front-end
   API call 401'd. /cxu-web on rotates a token into the state
   file and opens /cxu-web?token=...; core exchanges it for
   the session cookie. *)
let fresh_token () =
  let hex = "0123456789abcdef" in
  try
    let ic = open_in_bin "/dev/urandom" in
    let buf = Bytes.create 16 in
    really_input ic buf 0 16;
    close_in ic;
    String.init 32 (fun i ->
        let byte = Char.code (Bytes.get buf (i / 2)) in
        hex.[if i mod 2 = 0 then byte lsr 4 else byte land 15])
  with _ ->
    let state = Random.State.make_self_init () in
    String.init 32 (fun _ -> hex.[Random.State.int state 16])

let save state =
  try
    (try Unix.mkdir (config_dir ()) 0o755 with _ -> ());
    (* preserve theme/lang/splitview written by the web UI *)
    let existing =
      try
        let ic = open_in_bin (state_path ()) in
        let len = in_channel_length ic in
        let buf = Bytes.create len in
        really_input ic buf 0 len;
        close_in ic;
        match Json.parse (Bytes.to_string buf) with
        | Ok (Json.Object fields) -> fields
        | _ -> []
      with _ -> []
    in
    (* Keep only contract-valid web-UI fields (same contract
       as lib/cxu_web.ml settings): a corrupt or oversized
       value already on disk is dropped here instead of being
       preserved forever. *)
    let preserved =
      List.filter
        (fun (name, value) ->
          match (name, value) with
          | ("theme" | "lang" | "tab"), Json.String text ->
              String.length text <= 64
          | ("splitview" | "rightPanel"), Json.Bool _ -> true
          | _ -> false)
        existing
    in
    let fields =
      preserved
      @ [ ("enabled", Json.Bool state.enabled);
          ("port", Json.Number (string_of_int state.port)) ]
      @ (match state.token with
         | Some token -> [ ("token", Json.String token) ]
         | None -> [])
    in
    let oc = open_out_bin (state_path ()) in
    output_string oc (Json.to_string (Json.Object fields));
    close_out oc;
    (try Unix.chmod (state_path ()) 0o600 with _ -> ());
    Ok ()
  with exn -> Error (Printexc.to_string exn)

let listening port =
  try
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Unix.connect sock
      (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
    Unix.close sock;
    true
  with _ -> false

(* TCP connect alone proves nothing: any process may hold the
   port (user 2026-12-29: status said on + url while serve was
   not listening). Probe the cxu-web status route over HTTP;
   200 (open) or 401 (serve auth) both prove an ococ serve is
   answering on the port. *)
let serve_answering port =
  try
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Unix.connect sock
      (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
    let request =
      "GET /cxu-web/api/status HTTP/1.0\r\nHost: 127.0.0.1\r\n\
       Connection: close\r\n\r\n"
    in
    ignore
      (Unix.write sock (Bytes.of_string request) 0
         (String.length request));
    let ready, _, _ = Unix.select [ sock ] [] [] 1.0 in
    let ok =
      match ready with
      | [] -> false
      | _ ->
          let buf = Bytes.create 256 in
          let n = Unix.read sock buf 0 256 in
          let head = Bytes.sub_string buf 0 n in
          String.length head >= 12
          && String.sub head 0 5 = "HTTP/"
          && (String.sub head 9 3 = "200"
              || String.sub head 9 3 = "401")
    in
    Unix.close sock;
    ok
  with _ -> false

let find_binary () =
  let candidates =
    (match Sys.getenv_opt "OCOC_BIN" with
     | Some p when p <> "" -> [ p ]
     | _ -> [])
    @ [ "./opencode-fast"; "./opencode" ]
    @ (match Sys.getenv_opt "HOME" with
       | Some home ->
           [ Filename.concat home ".local/bin/opencode";
             Filename.concat home ".local/bin/opencode-fast" ]
       | None -> [])
    @ [ "/usr/local/bin/opencode"; "/usr/local/bin/opencode-fast" ]
    @ [ "opencode-fast"; "opencode" ]
  in
  List.find_opt
    (fun name ->
      if String.contains name '/' then Sys.file_exists name
      else
        let path =
          Option.value (Sys.getenv_opt "PATH") ~default:""
        in
        List.exists
          (fun dir ->
            Sys.file_exists (Filename.concat dir name))
          (String.split_on_char ':' path))
    candidates

let serve_log_path () =
  Filename.concat (config_dir ()) "cxu-web-serve.log"

let log_tail () =
  try
    let ic = open_in_bin (serve_log_path ()) in
    let len = in_channel_length ic in
    let start = max 0 (len - 400) in
    seek_in ic start;
    let buf = Bytes.create (len - start) in
    really_input ic buf 0 (len - start);
    close_in ic;
    String.trim (Bytes.to_string buf)
  with _ -> ""

(* Reuse a running serve on the port; otherwise spawn one
   detached (loopback default of serve) and only report
   success once it answers HTTP. A port held by something
   else, a serve that exits, or a serve that never answers
   is an explicit error, never a fake on. Spawn output goes
   to cxu-web-serve.log so the failure is diagnosable. *)
let ensure_serve port =
  if serve_answering port then Ok "serve already running (reused)"
  else if listening port then
    Error
      (Printf.sprintf
         "port %d is held by a process that is not an ococ \
          serve (no HTTP answer on /cxu-web/api/status); free \
          the port or pick another: /cxu-web on <port>"
         port)
  else
    match find_binary () with
    | None ->
        Error
          "no opencode-fast/opencode binary found (PATH, ./, \
           ~/.local/bin); start serve manually: opencode-fast \
           serve --port <port>, then /cxu-web on"
    | Some bin -> (
        try
          (try Unix.mkdir (config_dir ()) 0o755 with _ -> ());
          let log =
            Unix.openfile (serve_log_path ())
              [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
              0o644
          in
          let devnull =
            Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0
          in
          let pid =
            Unix.create_process bin
              [| bin; "serve"; "--port"; string_of_int port |]
              devnull log log
          in
          Unix.close devnull;
          Unix.close log;
          let rec wait n =
            if serve_answering port then
              Ok "serve started in background"
            else
              match Unix.waitpid [ Unix.WNOHANG ] pid with
              | 0, _ ->
                  if n <= 0 then
                    Error
                      ("serve spawned but not answering HTTP \
                        after 10s; log: " ^ serve_log_path ()
                      ^ "\n" ^ log_tail ())
                  else begin
                    Unix.sleepf 0.2;
                    wait (n - 1)
                  end
              | _, Unix.WEXITED code ->
                  Error
                    (Printf.sprintf
                       "serve exited (code %d) before \
                        listening; log: %s\n%s"
                       code (serve_log_path ()) (log_tail ()))
              | _, Unix.WSIGNALED signal ->
                  Error
                    (Printf.sprintf
                       "serve killed by signal %d before \
                        listening; log: %s\n%s"
                       signal (serve_log_path ()) (log_tail ()))
              | _, Unix.WSTOPPED _ ->
                  Unix.sleepf 0.2;
                  wait (n - 1)
          in
          wait 50
        with exn -> Error (Printexc.to_string exn))

let url port =
  let path =
    match (load ()).token with
    | Some token -> "/cxu-web?token=" ^ token
    | None -> "/cxu-web"
  in
  match Image_web_preview.preview_url ~port ~path with
  | Some proxy -> proxy
  | None -> Printf.sprintf "http://127.0.0.1:%d%s" port path

let open_browser url =
  (* best effort, like the original auth login openUrl *)
  let opener =
    if Sys.os_type = "Win32" then Some ("cmd", [| "cmd"; "/c"; "start"; ""; url |])
    else if Sys.file_exists "/usr/bin/open" then
      Some ("open", [| "open"; url |])
    else if Sys.file_exists "/usr/bin/xdg-open" then
      Some ("xdg-open", [| "xdg-open"; url |])
    else None
  in
  match opener with
  | None -> false
  | Some (bin, argv) -> (
      try
        let devnull = Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0 in
        ignore (Unix.create_process bin argv devnull devnull devnull);
        Unix.close devnull;
        true
      with _ -> false)

(* Status is the truth, not the state file: enabled with no
   serve answering self-heals by restarting serve; if that
   fails the lines say so and give the recovery command
   instead of presenting a dead URL as usable. *)
let status_lines () =
  let state = load () in
  if not state.enabled then
    [ "cxu-web: off";
      Printf.sprintf "port: %d (route 404, zero presence)"
        state.port;
      "turn on: /cxu-web on";
      "state: " ^ state_path () ]
  else if serve_answering state.port then
    [ "cxu-web: on";
      Printf.sprintf "port: %d (serve listening)" state.port;
      "url: " ^ url state.port;
      "state: " ^ state_path () ]
  else
    match ensure_serve state.port with
    | Ok note ->
        [ "cxu-web: on (serve was down, restarted)";
          Printf.sprintf "port: %d (serve listening, %s)"
            state.port note;
          "url: " ^ url state.port;
          "state: " ^ state_path () ]
    | Error message ->
        [ "cxu-web: on in state file, but serve is DOWN";
          Printf.sprintf "port: %d (serve not listening)"
            state.port;
          "url (unreachable): " ^ url state.port;
          "restart failed: " ^ message;
          "recover: /cxu-web on (retry) or /cxu-web off";
          "state: " ^ state_path () ]
