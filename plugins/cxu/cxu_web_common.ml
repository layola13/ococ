(* cxu web launcher (user 2026-12-28 front-end, 2027-01-01
   back-end into the cxu plugin package): owns the state
   file /cxu-web on|off writes, host serve reuse/spawn,
   the plugin web backend process (web executable beside
   this package's server/tui; it registers itself for the
   core's generic plugin-web reverse proxy), and URL
   presentation (web-container proxy URL via
   Image_web_preview detection). *)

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

(* ---- stale-serve detection (user 2026-12-30) ----
   Upgraded binary + old serve still listening on the port:
   /cxu-web on said "serve already running (reused)" and the
   browser kept hitting the pre-upgrade build (0.1.234 .map
   boot crash under a 0.1.239 TUI). Reuse is only allowed
   when the answering serve proves it is the current build:
   exchange the entry token for the session cookie, read
   /cxu-web/api/status, compare version (installed binary
   --help / plugin VERSION) and front-end asset digest.
   Missing/mismatched identity (every pre-0.1.240 serve) is
   stale: kill the listener and spawn the current binary. *)

let http_get port path cookie =
  try
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Unix.connect sock
      (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
    let request =
      "GET " ^ path ^ " HTTP/1.0\r\nHost: 127.0.0.1\r\n"
      ^ (match cookie with
         | Some c -> "Cookie: " ^ c ^ "\r\n"
         | None -> "")
      ^ "Connection: close\r\n\r\n"
    in
    ignore
      (Unix.write sock (Bytes.of_string request) 0
         (String.length request));
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 4096 in
    let rec read_all () =
      let ready, _, _ = Unix.select [ sock ] [] [] 2.0 in
      match ready with
      | [] -> ()
      | _ ->
          let n = Unix.read sock chunk 0 4096 in
          if n > 0 && Buffer.length buf < 262144 then begin
            Buffer.add_subbytes buf chunk 0 n;
            read_all ()
          end
    in
    read_all ();
    Unix.close sock;
    let raw = Buffer.contents buf in
    let status =
      if String.length raw >= 12 && String.sub raw 0 5 = "HTTP/"
      then int_of_string_opt (String.sub raw 9 3)
      else None
    in
    match status with
    | None -> None
    | Some code ->
        let split =
          let rec find i =
            if i + 4 > String.length raw then String.length raw
            else if String.sub raw i 4 = "\r\n\r\n" then i
            else find (i + 1)
          in
          find 0
        in
        let headers = String.sub raw 0 split in
        let body =
          if split + 4 <= String.length raw then
            String.sub raw (split + 4)
              (String.length raw - split - 4)
          else ""
        in
        Some (code, headers, body)
  with _ -> None

let cookie_of_headers headers =
  String.split_on_char '\n' headers
  |> List.filter_map (fun line ->
         let line = String.trim line in
         let lower = String.lowercase_ascii line in
         if
           String.length lower > 11
           && String.sub lower 0 11 = "set-cookie:"
         then
           let value =
             String.trim
               (String.sub line 11 (String.length line - 11))
           in
           Some
             (match String.index_opt value ';' with
              | Some i -> String.sub value 0 i
              | None -> value)
         else None)
  |> function
  | [] -> None
  | cookies -> Some (String.concat "; " cookies)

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

let version_of_binary bin =
  try
    let rd, wr = Unix.pipe () in
    let devnull = Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0 in
    let pid =
      Unix.create_process bin [| bin; "--help" |] devnull wr
        devnull
    in
    Unix.close wr;
    Unix.close devnull;
    let buf = Buffer.create 2048 in
    let chunk = Bytes.create 2048 in
    let rec drain () =
      let ready, _, _ = Unix.select [ rd ] [] [] 2.0 in
      match ready with
      | [] -> ()
      | _ ->
          let n = Unix.read rd chunk 0 2048 in
          if n > 0 then begin
            Buffer.add_subbytes buf chunk 0 n;
            if Buffer.length buf < 65536 then drain ()
          end
    in
    drain ();
    Unix.close rd;
    (try ignore (Unix.waitpid [] pid) with _ -> ());
    let text = Buffer.contents buf in
    let marker = "opencode-fast " in
    let rec find i =
      if i + String.length marker > String.length text then None
      else if String.sub text i (String.length marker) = marker
      then
        let rest =
          String.sub text (i + String.length marker)
            (String.length text - i - String.length marker)
        in
        let stop =
          let rec scan j =
            if j >= String.length rest then j
            else
              match rest.[j] with
              | '0' .. '9' | '.' -> scan (j + 1)
              | _ -> j
          in
          scan 0
        in
        if stop = 0 then None
        else Some (String.sub rest 0 stop)
      else find (i + 1)
    in
    find 0
  with _ -> None

let expected_version () =
  match find_binary () with
  | Some bin -> (
      match version_of_binary bin with
      | Some _ as v -> v
      | None ->
          let exe_dir = Filename.dirname Sys.executable_name in
          (match
             read_trimmed (Filename.concat exe_dir "VERSION")
           with
           | Some _ as v -> v
           | None ->
               read_trimmed
                 (Filename.concat (config_dir ())
                    "plugins/cxu/VERSION")))
  | None -> None

let expected_build () =
  let exe_dir = Filename.dirname Sys.executable_name in
  let candidates =
    [ Filename.concat (config_dir ())
        "plugins/cxu/web/assets/index.html";
      Filename.concat exe_dir "../cxu/web/assets/index.html";
      Filename.concat (config_dir ())
        "plugins/cxu-web/assets/index.html" ]
  in
  match List.find_opt Sys.file_exists candidates with
  | Some path -> (
      try Some (Digest.to_hex (Digest.file path)) with _ -> None)
  | None -> None

type identity = Current | Stale of string

let serve_identity port =
  let state = load () in
  let token =
    match state.token with
    | Some _ as t -> t
    | None ->
        let fresh = fresh_token () in
        (match save { state with token = Some fresh } with
         | Ok () -> Some fresh
         | Error _ -> None)
  in
  match token with
  | None -> Stale "no entry token to verify serve build"
  | Some token -> (
      match
        http_get port ("/cxu-web?token=" ^ token) None
      with
      | None -> Stale "serve did not answer token entry"
      | Some (_, headers, _) -> (
          match
            http_get port "/cxu-web/api/status"
              (cookie_of_headers headers)
          with
          | Some (200, _, body) -> (
              match Json.parse body with
              | Ok json ->
                  let version =
                    match Json.find "version" json with
                    | Some (Json.String v) -> Some v
                    | _ -> None
                  in
                  let build =
                    match Json.find "build" json with
                    | Some (Json.String b) when b <> "" -> Some b
                    | _ -> None
                  in
                  (match (expected_version (), version) with
                   | Some expected, Some actual
                     when expected <> actual ->
                       Stale
                         (Printf.sprintf
                            "serve version %s, installed %s"
                            actual expected)
                   | Some _, None ->
                       Stale
                         "serve predates build identity \
                          (pre-0.1.240)"
                   | _ -> (
                       match (expected_build (), build) with
                       | Some expected, Some actual
                         when expected <> actual ->
                           Stale
                             "serve front-end asset digest \
                              differs from installed plugin"
                       | _ -> Current))
              | Error _ -> Stale "status is not JSON")
          | Some (code, _, _) ->
              Stale
                (Printf.sprintf
                   "status HTTP %d after token entry" code)
          | None -> Stale "status did not answer"))

let listening_pids port =
  let from_proc () =
    let inodes = ref [] in
    List.iter
      (fun file ->
        match read_trimmed file with
        | None -> ()
        | Some text ->
            String.split_on_char '\n' text
            |> List.iter (fun line ->
                   let fields =
                     String.split_on_char ' ' line
                     |> List.filter (fun f -> f <> "")
                   in
                   match fields with
                   | _ :: local :: _ :: state :: _ :: _ :: _
                     :: _ :: _ :: inode :: _
                     when state = "0A" -> (
                       match String.rindex_opt local ':' with
                       | Some i ->
                           let hex =
                             String.sub local (i + 1)
                               (String.length local - i - 1)
                           in
                           (match int_of_string_opt ("0x" ^ hex) with
                            | Some p when p = port ->
                                inodes := inode :: !inodes
                            | _ -> ())
                       | None -> ())
                   | _ -> ()))
      [ "/proc/net/tcp"; "/proc/net/tcp6" ];
    if !inodes = [] then []
    else
      try
        Sys.readdir "/proc" |> Array.to_list
        |> List.filter_map (fun name ->
               match int_of_string_opt name with
               | None -> None
               | Some pid -> (
                   try
                     let fds =
                       Sys.readdir
                         (Printf.sprintf "/proc/%d/fd" pid)
                     in
                     let hit =
                       Array.exists
                         (fun fd ->
                           try
                             let target =
                               Unix.readlink
                                 (Printf.sprintf
                                    "/proc/%d/fd/%s" pid fd)
                             in
                             List.exists
                               (fun inode ->
                                 target
                                 = "socket:[" ^ inode ^ "]")
                               !inodes
                           with _ -> false)
                         fds
                     in
                     if hit then Some pid else None
                   with _ -> None))
      with _ -> []
  in
  match from_proc () with
  | [] -> (
      (* macOS / no /proc: lsof names the listener *)
      try
        let ic =
          Unix.open_process_in
            (Printf.sprintf
               "lsof -ti tcp:%d -sTCP:LISTEN 2>/dev/null" port)
        in
        let pids = ref [] in
        (try
           while true do
             match int_of_string_opt (String.trim (input_line ic)) with
             | Some pid -> pids := pid :: !pids
             | None -> ()
           done
         with End_of_file -> ());
        ignore (Unix.close_process_in ic);
        !pids
      with _ -> [])
  | pids -> pids

let pid_is_serve pid =
  match read_trimmed (Printf.sprintf "/proc/%d/cmdline" pid) with
  | None -> true (* no /proc: status already proved ococ *)
  | Some cmdline ->
      let rec contains i =
        if i + 5 > String.length cmdline then false
        else if String.sub cmdline i 5 = "serve" then true
        else contains (i + 1)
      in
      contains 0

let kill_stale_serve port =
  let pids =
    listening_pids port
    |> List.filter (fun pid ->
           pid <> Unix.getpid () && pid_is_serve pid)
  in
  match pids with
  | [] ->
      Error
        (Printf.sprintf
           "stale serve on port %d but its pid was not found; \
            stop it manually, then /cxu-web on"
           port)
  | _ ->
      List.iter
        (fun pid -> try Unix.kill pid Sys.sigterm with _ -> ())
        pids;
      let rec wait n =
        if not (listening port) then Ok ()
        else if n <= 0 then begin
          List.iter
            (fun pid -> try Unix.kill pid Sys.sigkill with _ -> ())
            pids;
          Unix.sleepf 0.5;
          if listening port then
            Error
              (Printf.sprintf
                 "stale serve on port %d did not stop; kill it \
                  manually, then /cxu-web on"
                 port)
          else Ok ()
        end
        else begin
          Unix.sleepf 0.2;
          wait (n - 1)
        end
      in
      wait 25

let spawn_serve port =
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
          (* Managed serve: it must not outlive the terminal
             that asked for it (field 2026-12-31: all
             terminals closed, backend still executing and
             compacting). Pass the TUI pid (this plugin
             host's parent); serve's parent watchdog exits
             when it dies. An explicitly started serve has
             no such env and stays resident. *)
          let env =
            Unix.environment () |> Array.to_list
            |> List.filter (fun entry ->
                   not
                     (String.length entry > 22
                     && String.sub entry 0 22
                        = "OCOC_SERVE_PARENT_PID="))
            |> fun entries ->
            Array.of_list
              (entries
              @ [
                  "OCOC_SERVE_PARENT_PID="
                  ^ string_of_int (Unix.getppid ());
                ])
          in
          let pid =
            Unix.create_process_env bin
              [| bin; "serve"; "--port"; string_of_int port |]
              env devnull log log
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

(* ---- plugin web backend process ----
   The back-end is this package's own `web` executable: it
   binds loopback ephemeral, registers
   <config>/plugin-web/cxu.json for the core proxy, and
   calls the host /api over dispatch. Reuse only a backend
   that proves current identity (version + front-end asset
   digest via its status route, direct with the registry
   secret); a stale one is stopped and respawned, same
   caliber as the stale-serve rule. *)

let registry_path () =
  Filename.concat
    (Filename.concat (config_dir ()) "plugin-web")
    "cxu.json"

type registry = { reg_port : int; reg_pid : int; reg_secret : string }

let read_registry () =
  match read_trimmed (registry_path ()) with
  | None -> None
  | Some text -> (
      match Json.parse text with
      | Ok json -> (
          match
            ( Option.bind (Json.find "upstreamPort" json) Json.as_int,
              Option.bind (Json.find "pid" json) Json.as_int,
              match Json.find "secret" json with
              | Some (Json.String secret) -> Some secret
              | _ -> None )
          with
          | Some port, Some pid, Some secret ->
              Some { reg_port = port; reg_pid = pid; reg_secret = secret }
          | _ -> None)
      | Error _ -> None)

let pid_alive pid =
  if Sys.os_type = "Win32" then true
  else
    try
      Unix.kill pid 0;
      true
    with Unix.Unix_error (Unix.ESRCH, _, _) -> false
    | _ -> true

let http_get_secret port path secret =
  try
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Unix.connect sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
    let request =
      "GET " ^ path ^ " HTTP/1.0\r\nHost: 127.0.0.1\r\n"
      ^ "x-plugin-web-secret: " ^ secret ^ "\r\n"
      ^ "Connection: close\r\n\r\n"
    in
    ignore
      (Unix.write sock (Bytes.of_string request) 0
         (String.length request));
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 4096 in
    let rec read_all () =
      let ready, _, _ = Unix.select [ sock ] [] [] 2.0 in
      match ready with
      | [] -> ()
      | _ ->
          let n = Unix.read sock chunk 0 4096 in
          if n > 0 && Buffer.length buf < 262144 then begin
            Buffer.add_subbytes buf chunk 0 n;
            read_all ()
          end
    in
    read_all ();
    Unix.close sock;
    let raw = Buffer.contents buf in
    if String.length raw >= 12 && String.sub raw 0 5 = "HTTP/" then
      let split =
        let rec find i =
          if i + 4 > String.length raw then String.length raw
          else if String.sub raw i 4 = "\r\n\r\n" then i
          else find (i + 1)
        in
        find 0
      in
      let body =
        if split + 4 <= String.length raw then
          String.sub raw (split + 4) (String.length raw - split - 4)
        else ""
      in
      Some (int_of_string_opt (String.sub raw 9 3), body)
    else None
  with _ -> None

let web_identity reg =
  match
    http_get_secret reg.reg_port "/cxu-web/api/status" reg.reg_secret
  with
  | Some (Some 200, body) -> (
      match Json.parse body with
      | Ok json ->
          let version =
            match Json.find "version" json with
            | Some (Json.String v) -> Some v
            | _ -> None
          in
          let build =
            match Json.find "build" json with
            | Some (Json.String b) when b <> "" -> Some b
            | _ -> None
          in
          (match (expected_version (), version) with
           | Some expected, Some actual when expected <> actual ->
               Stale
                 (Printf.sprintf "web backend version %s, installed %s"
                    actual expected)
           | Some _, None -> Stale "web backend has no version identity"
           | _ -> (
               match (expected_build (), build) with
               | Some expected, Some actual when expected <> actual ->
                   Stale "web backend front-end asset digest differs"
               | _ -> Current))
      | Error _ -> Stale "web backend status is not JSON")
  | _ -> Stale "web backend did not answer status"

let web_binary () =
  let exe_dir = Filename.dirname Sys.executable_name in
  let exe =
    if Sys.os_type = "Win32" then "web-backend.exe"
    else "web-backend"
  in
  let candidates =
    (match Sys.getenv_opt "CXU_WEB_BIN" with
     | Some path when path <> "" -> [ path ]
     | _ -> [])
    @ [
        Filename.concat exe_dir exe;
        Filename.concat (config_dir ()) ("plugins/cxu/" ^ exe);
        Filename.concat (Sys.getcwd ()) ("plugins/cxu/" ^ exe);
        Filename.concat exe_dir ("../cxu/" ^ exe);
      ]
  in
  List.find_opt
    (fun path ->
      try
        Unix.access path [ Unix.X_OK ];
        true
      with Unix.Unix_error _ -> false)
    candidates

let web_log_path () =
  Filename.concat (config_dir ()) "cxu-web-backend.log"

let spawn_web ~host_port =
  match web_binary () with
  | None ->
      Error
        "cxu web backend executable not found (plugins/cxu/web-backend); \
         reinstall the cxu plugin package, then /cxu-web on"
  | Some bin -> (
      try
        (try Unix.mkdir (config_dir ()) 0o755 with _ -> ());
        let log =
          Unix.openfile (web_log_path ())
            [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
            0o644
        in
        let devnull =
          Unix.openfile
            (if Sys.os_type = "Win32" then "NUL" else "/dev/null")
            [ Unix.O_RDONLY ] 0
        in
        (* Backend lifecycle follows the terminal that asked
           for it (parent pid = this plugin host's parent),
           and it exits on its own when the state turns off. *)
        let env =
          Unix.environment () |> Array.to_list
          |> List.filter (fun entry ->
                 not
                   (String.length entry > 22
                   && String.sub entry 0 22
                      = "PLUGIN_WEB_PARENT_PID=")
                 && not
                      (String.length entry > 21
                      && String.sub entry 0 21
                         = "PLUGIN_WEB_HOST_PORT=")
                 && not
                      (String.length entry > 18
                      && String.sub entry 0 18
                         = "PLUGIN_WEB_SECRET="))
          |> fun entries ->
          Array.of_list
            (entries
            @ [
                "PLUGIN_WEB_PARENT_PID="
                ^ string_of_int (Unix.getppid ());
                "PLUGIN_WEB_HOST_PORT=" ^ string_of_int host_port;
              ])
        in
        let pid =
          Unix.create_process_env bin [| bin |] env devnull log log
        in
        Unix.close devnull;
        Unix.close log;
        let rec wait n =
          match read_registry () with
          | Some reg when reg.reg_pid = pid -> (
              match web_identity reg with
              | Current -> Ok "web backend started"
              | Stale _ ->
                  if n <= 0 then
                    Error
                      ("web backend spawned but status not current; \
                        log: " ^ web_log_path ())
                  else begin
                    Unix.sleepf 0.2;
                    wait (n - 1)
                  end)
          | _ -> (
              match Unix.waitpid [ Unix.WNOHANG ] pid with
              | 0, _ ->
                  if n <= 0 then
                    Error
                      ("web backend spawned but did not register; \
                        log: " ^ web_log_path ())
                  else begin
                    Unix.sleepf 0.2;
                    wait (n - 1)
                  end
              | _, Unix.WEXITED code ->
                  Error
                    (Printf.sprintf
                       "web backend exited (code %d); log: %s" code
                       (web_log_path ()))
              | _, Unix.WSIGNALED signal ->
                  Error
                    (Printf.sprintf
                       "web backend killed by signal %d; log: %s"
                       signal (web_log_path ()))
              | _, Unix.WSTOPPED _ ->
                  Unix.sleepf 0.2;
                  wait (n - 1))
        in
        wait 50
      with exn -> Error (Printexc.to_string exn))

(* Stop the backend and leave a disabled registration
   tombstone: the core proxy answers the plugin's owned
   prefixes 404 (zero presence) instead of falling back to
   the native web shell, until the next on overwrites it. *)
let stop_web () =
  match read_registry () with
  | None -> ()
  | Some reg ->
      if reg.reg_pid <> Unix.getpid () && pid_alive reg.reg_pid then
        (try Unix.kill reg.reg_pid Sys.sigterm with _ -> ());
      (try
         let dir = Filename.dirname (registry_path ()) in
         (try Unix.mkdir dir 0o755 with _ -> ());
         let oc = open_out_bin (registry_path ()) in
         output_string oc
           (Json.to_string
              (Json.Object
                 [
                   ("id", Json.String "cxu");
                   ("enabled", Json.Bool false);
                   ("upstreamPort", Json.Number "0");
                   ("pid", Json.Number (string_of_int reg.reg_pid));
                   ("secret", Json.String "");
                   ( "prefixes",
                     Json.Array [ Json.String "/cxu-web" ] );
                 ]));
         close_out oc;
         (try Unix.chmod (registry_path ()) 0o600 with _ -> ())
       with _ -> ())

let ensure_web ~host_port =
  match read_registry () with
  | Some reg when reg.reg_port > 0 && pid_alive reg.reg_pid -> (
      match web_identity reg with
      | Current -> Ok "web backend already running (reused)"
      | Stale why ->
          stop_web ();
          let rec wait_gone n =
            if not (pid_alive reg.reg_pid) || n <= 0 then ()
            else begin
              Unix.sleepf 0.2;
              wait_gone (n - 1)
            end
          in
          wait_gone 25;
          if pid_alive reg.reg_pid then
            (try Unix.kill reg.reg_pid Sys.sigkill with _ -> ());
          (match spawn_web ~host_port with
           | Ok _ ->
               Ok ("stale web backend restarted (" ^ why ^ ")")
           | Error message -> Error message))
  | _ -> spawn_web ~host_port

(* Server-part startup: state already on (previous terminal
   / manually started serve) -> bring the backend up so the
   core proxy has an upstream; off stays zero presence.
   Background thread at the call site; never blocks load. *)
let ensure_web_on_startup () =
  try
    let state = load () in
    if state.enabled then ignore (ensure_web ~host_port:state.port)
  with _ -> ()

(* Reuse only a serve that proves it is the current build;
   a stale (pre-upgrade) serve is stopped and respawned from
   the installed binary. A port held by something else, a
   serve that exits, or a serve that never answers is an
   explicit error, never a fake on. *)
let ensure_serve port =
  match ensure_web ~host_port:port with
  | Error message -> Error message
  | Ok _ ->
  if serve_answering port then
    match serve_identity port with
    | Current -> Ok "serve already running (reused, current build)"
    | Stale why -> (
        match kill_stale_serve port with
        | Error message -> Error message
        | Ok () -> (
            match spawn_serve port with
            | Ok _ ->
                Ok
                  ("stale serve restarted with current build ("
                  ^ why ^ ")")
            | Error message -> Error message))
  else if listening port then
    Error
      (Printf.sprintf
         "port %d is held by a process that is not an ococ \
          serve (no HTTP answer on /cxu-web/api/status); free \
          the port or pick another: /cxu-web on <port>"
         port)
  else spawn_serve port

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
  else
    match ensure_serve state.port with
    | Ok note ->
        [ "cxu-web: on";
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


let copy_to_clipboard text =
  let tools =
    [ ("wl-copy", [| "wl-copy" |]);
      ("xclip", [| "xclip"; "-selection"; "clipboard" |]);
      ("xsel", [| "xsel"; "--clipboard"; "--input" |]);
      ("pbcopy", [| "pbcopy" |]);
      ("clip.exe", [| "clip.exe" |]) ]
  in
  let find name =
    let path = Option.value (Sys.getenv_opt "PATH") ~default:"" in
    List.exists
      (fun dir -> Sys.file_exists (Filename.concat dir name))
      (String.split_on_char ':' path)
  in
  match List.find_opt (fun (name, _) -> find name) tools with
  | None -> false
  | Some (bin, argv) -> (
      try
        let rd, wr = Unix.pipe () in
        let devnull = Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0 in
        let pid = Unix.create_process bin argv rd devnull devnull in
        Unix.close rd;
        ignore (Unix.write wr (Bytes.of_string text) 0 (String.length text));
        Unix.close wr;
        Unix.close devnull;
        match Unix.waitpid [] pid with
        | _, Unix.WEXITED 0 -> true
        | _ -> false
      with _ -> false)
