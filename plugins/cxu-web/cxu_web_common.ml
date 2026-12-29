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

type state = { enabled : bool; port : int }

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
         | None -> 4096) }
  with _ -> { enabled = false; port = 4096 }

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
    in
    let oc = open_out_bin (state_path ()) in
    output_string oc (Json.to_string (Json.Object fields));
    close_out oc;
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

let find_binary () =
  let candidates =
    (match Sys.getenv_opt "OCOC_BIN" with
     | Some p when p <> "" -> [ p ]
     | _ -> [])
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

(* Reuse a running serve on the port; otherwise spawn one
   detached (loopback default of serve). Returns a note. *)
let ensure_serve port =
  if listening port then Ok "serve already running (reused)"
  else
    match find_binary () with
    | None ->
        Error
          "no opencode-fast/opencode binary found; start serve \
           manually: opencode-fast serve --port <port>"
    | Some bin -> (
        try
          let devnull =
            Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0
          in
          let pid =
            Unix.create_process bin
              [| bin; "serve"; "--port"; string_of_int port |]
              devnull devnull devnull
          in
          Unix.close devnull;
          ignore pid;
          let rec wait n =
            if listening port then
              Ok "serve started in background"
            else if n <= 0 then
              Error "serve spawned but port not listening yet"
            else begin
              Unix.sleepf 0.2;
              wait (n - 1)
            end
          in
          wait 25
        with exn -> Error (Printexc.to_string exn))

let url port =
  match Image_web_preview.preview_url ~port ~path:"/cxu-web" with
  | Some proxy -> proxy
  | None -> Printf.sprintf "http://127.0.0.1:%d/cxu-web" port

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

let status_lines () =
  let state = load () in
  [ Printf.sprintf "cxu-web: %s"
      (if state.enabled then "on" else "off");
    Printf.sprintf "port: %d (%s)" state.port
      (if listening state.port then "serve listening"
       else "serve not listening");
    "url: " ^ url state.port;
    "state: " ^ state_path () ]
