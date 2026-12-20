(* --proxy: opencode-fast addition (the original v2.5.1 CLI has no
   --proxy flag; proxy there is environment-only, see
   docs/PROXY.md). Static proxy selection only: no polling, no
   failover, the chosen proxy stays for the whole run.

     occ --proxy <url>   explicit proxy URL (http/https/socks5/
                         socks5h, or bare host:port as http)
     occ --proxy         local sing-box mixed inbound: reuse the
                         saved config when present; otherwise
                         prompt for a node link (skippable --
                         skipping keeps the system proxy
                         environment), save a generated config
                         under the user config directory, start
                         sing-box, and point the proxy
                         environment at its mixed port. When a
                         saved/generated config needs sing-box
                         but it is not installed, ask (y/n)
                         whether to install it now and continue
                         with that config; declining prints the
                         manual install guidance.
     occ                 untouched: system proxy environment,
                         exactly as before.

   Node links carry credentials: they are read with terminal
   echo off, written only to the user config file (0600), and
   never echoed to stdout/stderr/logs. *)

type mode = Explicit of string | Auto

let proxy_schemes = [ "http"; "https"; "socks5"; "socks5h" ]

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let scheme_of url =
  match String.index_opt url ':' with
  | Some i
    when i + 2 < String.length url
         && url.[i + 1] = '/' && url.[i + 2] = '/' ->
      Some (String.lowercase_ascii (String.sub url 0 i))
  | _ -> None

(* Bare host:port (curl convention, sqrequest treats it as http). *)
let bare_host_port value =
  (not (String.contains value '/'))
  && (not (String.contains value ' '))
  &&
  match String.rindex_opt value ':' with
  | Some i when i > 0 && i + 1 < String.length value ->
      let port = String.sub value (i + 1) (String.length value - i - 1) in
      String.for_all (fun c -> c >= '0' && c <= '9') port
  | _ -> false

let looks_like_proxy_url value =
  match scheme_of value with
  | Some scheme -> List.mem scheme proxy_schemes
  | None -> bare_host_port value

let validate_explicit value =
  if value = "" then Error "--proxy: missing proxy URL"
  else if String.contains value ' ' || String.contains value '\t' then
    Error "--proxy: invalid proxy URL"
  else
    match scheme_of value with
    | Some scheme when List.mem scheme proxy_schemes -> Ok value
    | Some _ ->
        Error
          "--proxy: unsupported proxy URL scheme (use http://, \
           https://, socks5:// or socks5h://)"
    | None when bare_host_port value -> Ok ("http://" ^ value)
    | None -> Error "--proxy: invalid proxy URL"

(* Take --proxy out of argv (before a literal --), like --mem in
   bin/main.ml. "--proxy <url>" consumes the next argument only
   when it looks like a proxy URL, so "--proxy run hi" stays the
   bare form followed by the run subcommand. Last one wins. *)
let extract args =
  let rec go acc mode = function
    | [] -> Ok (List.rev acc, mode)
    | "--" :: rest -> Ok (List.rev_append acc ("--" :: rest), mode)
    | "--proxy" :: next :: rest when looks_like_proxy_url next ->
        go acc (Some (Explicit next)) rest
    | "--proxy" :: rest -> go acc (Some Auto) rest
    | arg :: rest when starts_with arg "--proxy=" ->
        let value = String.sub arg 8 (String.length arg - 8) in
        if value = "" then
          Error
            "--proxy: missing proxy URL (use --proxy <url>, \
             --proxy=<url>, or bare --proxy for sing-box)"
        else go acc (Some (Explicit value)) rest
    | arg :: rest -> go (arg :: acc) mode rest
  in
  go [] None args

let unset_env name = try Pty.unsetenv name with _ -> ()

let set_proxy_env url =
  List.iter unset_env
    [ "http_proxy"; "https_proxy"; "all_proxy"; "HTTP_PROXY";
      "HTTPS_PROXY"; "ALL_PROXY" ];
  match scheme_of url with
  | Some ("socks5" | "socks5h") ->
      Unix.putenv "ALL_PROXY" url;
      Unix.putenv "all_proxy" url
  | _ ->
      Unix.putenv "HTTP_PROXY" url;
      Unix.putenv "http_proxy" url;
      Unix.putenv "HTTPS_PROXY" url;
      Unix.putenv "https_proxy" url

let apply_explicit value =
  match validate_explicit value with
  | Error _ as e -> e
  | Ok url ->
      set_proxy_env url;
      Ok ()

(* ---------- node link -> sing-box outbound ---------- *)

let hex_val c =
  match c with
  | '0' .. '9' -> Char.code c - Char.code '0'
  | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
  | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
  | _ -> -1

let percent_decode s =
  let buf = Buffer.create (String.length s) in
  let rec go i =
    if i < String.length s then
      if
        s.[i] = '%' && i + 2 < String.length s
        && hex_val s.[i + 1] >= 0 && hex_val s.[i + 2] >= 0
      then begin
        Buffer.add_char buf
          (Char.chr (hex_val s.[i + 1] * 16 + hex_val s.[i + 2]));
        go (i + 3)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let base64_decode s =
  let value c =
    match c with
    | 'A' .. 'Z' -> Char.code c - Char.code 'A'
    | 'a' .. 'z' -> Char.code c - Char.code 'a' + 26
    | '0' .. '9' -> Char.code c - Char.code '0' + 52
    | '+' | '-' -> 62
    | '/' | '_' -> 63
    | _ -> -1
  in
  let s =
    String.trim s
    |> String.map (fun c -> if c = '\n' || c = '\r' then ' ' else c)
  in
  let chars =
    List.init (String.length s) (String.get s)
    |> List.filter (fun c -> c <> ' ' && c <> '=')
  in
  if List.exists (fun c -> value c < 0) chars then None
  else
    let buf = Buffer.create (List.length chars * 3 / 4 + 3) in
    let rec go = function
      | a :: b :: c :: d :: rest ->
          let n =
            (value a lsl 18) lor (value b lsl 12) lor (value c lsl 6)
            lor value d
          in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
          Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
          Buffer.add_char buf (Char.chr (n land 0xff));
          go rest
      | [ a; b; c ] ->
          let n = (value a lsl 18) lor (value b lsl 12) lor (value c lsl 6) in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
          Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff))
      | [ a; b ] ->
          let n = (value a lsl 18) lor (value b lsl 12) in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff))
      | _ -> ()
    in
    go chars;
    Some (Buffer.contents buf)

type node_url = {
  userinfo : string;
  host : string;
  port : int;
  query : (string * string) list;
}

let parse_node_url rest =
  let rest =
    match String.index_opt rest '#' with
    | Some i -> String.sub rest 0 i
    | None -> rest
  in
  let authority, query =
    match String.index_opt rest '?' with
    | Some i ->
        ( String.sub rest 0 i,
          String.sub rest (i + 1) (String.length rest - i - 1) )
    | None -> (rest, "")
  in
  let authority =
    match String.index_opt authority '/' with
    | Some i -> String.sub authority 0 i
    | None -> authority
  in
  let query =
    if query = "" then []
    else
      String.split_on_char '&' query
      |> List.filter_map (fun pair ->
             match String.index_opt pair '=' with
             | Some i ->
                 Some
                   ( percent_decode (String.sub pair 0 i),
                     percent_decode
                       (String.sub pair (i + 1)
                          (String.length pair - i - 1)) )
             | None -> Some (percent_decode pair, ""))
  in
  match String.rindex_opt authority '@' with
  | None -> None
  | Some at -> (
      let userinfo = percent_decode (String.sub authority 0 at) in
      let hostport =
        String.sub authority (at + 1) (String.length authority - at - 1)
      in
      let host, port =
        if starts_with hostport "[" then
          match String.index_opt hostport ']' with
          | Some close
            when close + 2 < String.length hostport
                 && hostport.[close + 1] = ':' ->
              ( String.sub hostport 1 (close - 1),
                String.sub hostport (close + 2)
                  (String.length hostport - close - 2) )
          | _ -> ("", "")
        else
          match String.rindex_opt hostport ':' with
          | Some i ->
              ( String.sub hostport 0 i,
                String.sub hostport (i + 1)
                  (String.length hostport - i - 1) )
          | None -> (hostport, "")
      in
      match int_of_string_opt port with
      | Some port when host <> "" && port > 0 && port <= 65535 ->
          Some { userinfo; host = percent_decode host; port; query }
      | _ -> None)

let q node key = List.assoc_opt key node.query

let json_string s = Json.String s
let json_int n = Json.Number (string_of_int n)
let json_bool b = Json.Bool b

let tls_object node ~default_enabled =
  let security =
    Option.value (q node "security") ~default:"" |> String.lowercase_ascii
  in
  let enabled =
    if security = "tls" || security = "reality" then true
    else if security = "none" then false
    else default_enabled
  in
  if not enabled then None
  else
    let fields = [ ("enabled", json_bool true) ] in
    let fields =
      match q node "sni" with
      | Some sni when sni <> "" -> fields @ [ ("server_name", json_string sni) ]
      | _ -> fields
    in
    let fields =
      match q node "alpn" with
      | Some alpn when alpn <> "" ->
          fields
          @ [ ( "alpn",
                Json.Array
                  (String.split_on_char ',' alpn |> List.map json_string) )
            ]
      | _ -> fields
    in
    let fields =
      match q node "fp" with
      | Some fp when fp <> "" ->
          fields
          @ [ ( "utls",
                Json.Object
                  [ ("enabled", json_bool true);
                    ("fingerprint", json_string fp) ] ) ]
      | _ -> fields
    in
    let fields =
      if security = "reality" then
        let reality =
          [ ("enabled", json_bool true) ]
          @ (match q node "pbk" with
             | Some pbk -> [ ("public_key", json_string pbk) ]
             | None -> [])
          @ (match q node "sid" with
             | Some sid -> [ ("short_id", json_string sid) ]
             | None -> [])
        in
        fields @ [ ("reality", Json.Object reality) ]
      else fields
    in
    let fields =
      match q node "insecure" with
      | Some ("1" | "true") -> fields @ [ ("insecure", json_bool true) ]
      | _ -> fields
    in
    Some (Json.Object fields)

let transport_object node =
  let kind =
    Option.value (q node "type") ~default:"tcp" |> String.lowercase_ascii
  in
  match kind with
  | "tcp" | "raw" | "" -> None
  | "ws" ->
      let fields = [ ("type", json_string "ws") ] in
      let fields =
        match q node "path" with
        | Some path when path <> "" -> fields @ [ ("path", json_string path) ]
        | _ -> fields
      in
      let fields =
        match q node "host" with
        | Some host when host <> "" ->
            fields
            @ [ ("headers", Json.Object [ ("Host", json_string host) ]) ]
        | _ -> fields
      in
      Some (Json.Object fields)
  | "grpc" ->
      let fields = [ ("type", json_string "grpc") ] in
      let fields =
        match q node "serviceName" with
        | Some name when name <> "" ->
            fields @ [ ("service_name", json_string name) ]
        | _ -> fields
      in
      Some (Json.Object fields)
  | "httpupgrade" ->
      let fields = [ ("type", json_string "httpupgrade") ] in
      let fields =
        match q node "host" with
        | Some host when host <> "" -> fields @ [ ("host", json_string host) ]
        | _ -> fields
      in
      let fields =
        match q node "path" with
        | Some path when path <> "" -> fields @ [ ("path", json_string path) ]
        | _ -> fields
      in
      Some (Json.Object fields)
  | "http" | "h2" ->
      let fields = [ ("type", json_string "http") ] in
      let fields =
        match q node "host" with
        | Some host when host <> "" ->
            fields
            @ [ ( "host",
                  Json.Array
                    (String.split_on_char ',' host |> List.map json_string) )
              ]
        | _ -> fields
      in
      let fields =
        match q node "path" with
        | Some path when path <> "" -> fields @ [ ("path", json_string path) ]
        | _ -> fields
      in
      Some (Json.Object fields)
  | _ -> None

let with_tls_transport node ~default_tls fields =
  let fields =
    match tls_object node ~default_enabled:default_tls with
    | Some tls -> fields @ [ ("tls", tls) ]
    | None -> fields
  in
  match transport_object node with
  | Some transport -> fields @ [ ("transport", transport) ]
  | None -> fields

let base_outbound kind node =
  [ ("type", json_string kind); ("tag", json_string "proxy");
    ("server", json_string node.host); ("server_port", json_int node.port) ]

let outbound_of_node raw =
  let raw = String.trim raw in
  if raw = "" then Error "empty node"
  else if starts_with raw "{" then
    (* A pasted sing-box outbound object, used as-is (tag forced). *)
    match Json.parse raw with
    | Ok (Json.Object fields) -> (
        match Json.find "type" (Json.Object fields) with
        | Some (Json.String _) ->
            let fields =
              List.filter (fun (k, _) -> k <> "tag") fields
              @ [ ("tag", json_string "proxy") ]
            in
            Ok (Json.Object fields)
        | _ -> Error "outbound JSON needs a \"type\" field")
    | _ -> Error "invalid outbound JSON"
  else
    match scheme_of raw with
    | None -> Error "unrecognized node format"
    | Some scheme -> (
        let rest =
          String.sub raw
            (String.length scheme + 3)
            (String.length raw - String.length scheme - 3)
        in
        match scheme with
        | "vless" -> (
            match parse_node_url rest with
            | None -> Error "invalid vless node link"
            | Some node ->
                let fields =
                  base_outbound "vless" node
                  @ [ ("uuid", json_string node.userinfo) ]
                in
                let fields =
                  match q node "flow" with
                  | Some flow when flow <> "" ->
                      fields @ [ ("flow", json_string flow) ]
                  | _ -> fields
                in
                Ok
                  (Json.Object
                     (with_tls_transport node ~default_tls:false fields)))
        | "trojan" -> (
            match parse_node_url rest with
            | None -> Error "invalid trojan node link"
            | Some node ->
                let fields =
                  base_outbound "trojan" node
                  @ [ ("password", json_string node.userinfo) ]
                in
                Ok
                  (Json.Object
                     (with_tls_transport node ~default_tls:true fields)))
        | "hysteria2" | "hy2" -> (
            match parse_node_url rest with
            | None -> Error "invalid hysteria2 node link"
            | Some node ->
                let fields =
                  base_outbound "hysteria2" node
                  @ [ ("password", json_string node.userinfo) ]
                in
                let fields =
                  match (q node "obfs", q node "obfs-password") with
                  | Some obfs, Some password when obfs <> "" ->
                      fields
                      @ [ ( "obfs",
                            Json.Object
                              [ ("type", json_string obfs);
                                ("password", json_string password) ] ) ]
                  | _ -> fields
                in
                let fields =
                  match tls_object node ~default_enabled:true with
                  | Some tls -> fields @ [ ("tls", tls) ]
                  | None -> fields
                in
                Ok (Json.Object fields))
        | "ss" -> (
            (* ss://base64(method:password)@host:port or the legacy
               ss://base64(method:password@host:port) form. *)
            let parsed =
              match parse_node_url rest with
              | Some node -> (
                  let credentials =
                    if String.contains node.userinfo ':' then
                      Some node.userinfo
                    else base64_decode node.userinfo
                  in
                  match credentials with
                  | Some credentials -> (
                      match String.index_opt credentials ':' with
                      | Some i ->
                          Some
                            ( String.sub credentials 0 i,
                              String.sub credentials (i + 1)
                                (String.length credentials - i - 1),
                              node )
                      | None -> None)
                  | None -> None)
              | None -> (
                  let body =
                    match String.index_opt rest '#' with
                    | Some i -> String.sub rest 0 i
                    | None -> rest
                  in
                  match base64_decode body with
                  | Some decoded -> (
                      match parse_node_url decoded with
                      | Some node -> (
                          match String.index_opt node.userinfo ':' with
                          | Some i ->
                              Some
                                ( String.sub node.userinfo 0 i,
                                  String.sub node.userinfo (i + 1)
                                    (String.length node.userinfo - i - 1),
                                  node )
                          | None -> None)
                      | None -> None)
                  | None -> None)
            in
            match parsed with
            | None -> Error "invalid shadowsocks node link"
            | Some (method_, password, node) ->
                Ok
                  (Json.Object
                     (base_outbound "shadowsocks" node
                     @ [ ("method", json_string method_);
                         ("password", json_string password) ])))
        | "vmess" -> (
            let body =
              match String.index_opt rest '#' with
              | Some i -> String.sub rest 0 i
              | None -> rest
            in
            match base64_decode body with
            | None -> Error "invalid vmess node link"
            | Some decoded -> (
                match Json.parse decoded with
                | Ok (Json.Object _ as obj) ->
                    let get key =
                      match Json.find key obj with
                      | Some (Json.String s) -> s
                      | Some (Json.Number n) -> n
                      | _ -> ""
                    in
                    let host = get "add" in
                    let port = int_of_string_opt (get "port") in
                    let uuid = get "id" in
                    if host = "" || uuid = "" || port = None then
                      Error "invalid vmess node link"
                    else
                      let node =
                        { userinfo = uuid; host;
                          port = Option.get port;
                          query =
                            [ ("type", get "net"); ("host", get "host");
                              ("path", get "path");
                              ("security", get "tls");
                              ("sni", get "sni") ] }
                      in
                      let fields =
                        base_outbound "vmess" node
                        @ [ ("uuid", json_string uuid);
                            ( "security",
                              json_string
                                (let scy = get "scy" in
                                 if scy = "" then "auto" else scy) );
                            ( "alter_id",
                              json_int
                                (Option.value
                                   (int_of_string_opt (get "aid"))
                                   ~default:0) ) ]
                      in
                      Ok
                        (Json.Object
                           (with_tls_transport node ~default_tls:false
                              fields))
                | _ -> Error "invalid vmess node link"))
        | _ ->
            Error
              "unsupported node link (use vless://, vmess://, \
               trojan://, ss://, hysteria2://, or a sing-box \
               outbound JSON object)")

let config_of_outbound ~port outbound =
  Json.Object
    [ ("log", Json.Object [ ("level", json_string "warn") ]);
      ( "inbounds",
        Json.Array
          [ Json.Object
              [ ("type", json_string "mixed");
                ("tag", json_string "mixed-in");
                ("listen", json_string "127.0.0.1");
                ("listen_port", json_int port) ] ] );
      ( "outbounds",
        Json.Array
          [ outbound;
            Json.Object
              [ ("type", json_string "direct");
                ("tag", json_string "direct") ] ] );
      ("route", Json.Object [ ("final", json_string "proxy") ]) ]

(* ---------- sing-box discovery / start ---------- *)

let find_sing_box () =
  let candidates =
    (match Sys.getenv_opt "SINGBOX_BIN" with
     | Some path when path <> "" -> [ path ]
     | _ -> [])
    @ (match Sys.getenv_opt "PATH" with
       | Some path ->
           String.split_on_char ':' path
           |> List.map (fun dir ->
                  if dir = "" then "sing-box" else dir ^ "/sing-box")
       | None -> [])
    @ [ Filename.concat (Global_paths.current ()).Global_paths.bin
          "sing-box";
        "/usr/local/bin/sing-box"; "/usr/bin/sing-box" ]
  in
  List.find_opt
    (fun path ->
      try Unix.access path [ Unix.X_OK ]; true
      with Unix.Unix_error _ -> false)
    candidates

let config_target () =
  match Sys.getenv_opt "SINGBOX_CONFIG" with
  | Some path when path <> "" -> path
  | _ ->
      Filename.concat (Global_paths.current ()).Global_paths.config
        "sing-box.json"

let existing_config () =
  let target = config_target () in
  if Sys.file_exists target then Some target
  else if
    Sys.getenv_opt "SINGBOX_CONFIG" = None
    && Sys.file_exists "/etc/sing-box/config.json"
  then Some "/etc/sing-box/config.json"
  else None

let port_of_config path =
  try
    let ic = open_in path in
    let text =
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () -> In_channel.input_all ic)
    in
    match Json.parse text with
    | Ok obj -> (
        match Json.find "inbounds" obj with
        | Some (Json.Array inbounds) ->
            List.find_map
              (fun inbound ->
                match Json.find "listen_port" inbound with
                | Some value -> Json.as_int value
                | None -> None)
              inbounds
        | _ -> None)
    | Error _ -> None
  with _ -> None

(* Random free port for a generated config: never a fixed
   well-known proxy port (10808/8080/1080/...). *)
let free_port () =
  let rec attempt () =
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    let port =
      Fun.protect
        ~finally:(fun () -> Unix.close sock)
        (fun () ->
          Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
          match Unix.getsockname sock with
          | Unix.ADDR_INET (_, port) -> port
          | _ -> 0)
    in
    if port <= 1024 || List.mem port [ 1080; 3128; 7890; 8080; 10808 ]
    then attempt ()
    else port
  in
  attempt ()

let port_listening port =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () -> try Unix.close sock with _ -> ())
    (fun () ->
      Unix.set_nonblock sock;
      try
        Unix.connect sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
        true
      with
      | Unix.Unix_error (Unix.EINPROGRESS, _, _) -> (
          match Unix.select [] [ sock ] [] 0.3 with
          | _, _ :: _, _ -> (
              match Unix.getsockopt_error sock with
              | None -> true
              | Some _ -> false)
          | _ -> false)
      | Unix.Unix_error _ -> false)

let set_mixed_env port =
  let http = Printf.sprintf "http://127.0.0.1:%d" port in
  let socks = Printf.sprintf "socks5h://127.0.0.1:%d" port in
  Unix.putenv "HTTP_PROXY" http;
  Unix.putenv "http_proxy" http;
  Unix.putenv "HTTPS_PROXY" http;
  Unix.putenv "https_proxy" http;
  Unix.putenv "ALL_PROXY" socks;
  Unix.putenv "all_proxy" socks

let start_sing_box bin config port =
  if port_listening port then begin
    set_mixed_env port;
    Ok ()
  end
  else
    let log_path =
      Filename.concat (Global_paths.current ()).Global_paths.state
        "sing-box.log"
    in
    try
      Global_paths.mkdir_p (Filename.dirname log_path);
      let log_fd =
        Unix.openfile log_path
          [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND ]
          0o600
      in
      let devnull = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
      let pid =
        Unix.create_process bin [| bin; "run"; "-c"; config |] devnull
          log_fd log_fd
      in
      Unix.close log_fd;
      Unix.close devnull;
      let rec wait tries =
        if port_listening port then begin
          set_mixed_env port;
          Ok ()
        end
        else if tries <= 0 then
          Error
            (Printf.sprintf
               "--proxy: sing-box did not start listening on \
                127.0.0.1:%d (see %s)"
               port log_path)
        else
          match Unix.waitpid [ Unix.WNOHANG ] pid with
          | 0, _ ->
              Unix.sleepf 0.1;
              wait (tries - 1)
          | _, _ ->
              Error
                (Printf.sprintf
                   "--proxy: sing-box exited during startup (see %s)"
                   log_path)
      in
      wait 50
    with Unix.Unix_error (err, _, _) ->
      Error
        (Printf.sprintf "--proxy: cannot start sing-box: %s"
           (Unix.error_message err))

let write_config path config =
  try
    Global_paths.mkdir_p (Filename.dirname path);
    let fd =
      Unix.openfile path
        [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
        0o600
    in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        (try Unix.fchmod fd 0o600 with _ -> ());
        let text = Json.to_string_pretty config ^ "\n" in
        let rec write_all off =
          if off < String.length text then
            let n =
              Unix.write_substring fd text off (String.length text - off)
            in
            write_all (off + n)
        in
        write_all 0);
    Ok ()
  with Unix.Unix_error (err, _, _) ->
    Error
      (Printf.sprintf "--proxy: cannot write sing-box config: %s"
         (Unix.error_message err))

let manual_install_guidance =
  "[proxy] 手动安装 sing-box:\n\
  \  Arch: sudo pacman -S sing-box\n\
  \  macOS: brew install sing-box\n\
  \  Debian/Ubuntu/Fedora: 从 https://sing-box.sagernet.org/ \
   按官方说明添加软件源后安装，\n\
  \  或从 https://github.com/SagerNet/sing-box/releases \
   下载官方二进制放到 PATH。\n\
  \  安装后重新运行 --proxy 即可使用已保存的配置。"

let print_install_guidance () =
  prerr_endline "[proxy] sing-box 未安装 (sing-box is not installed).";
  prerr_endline manual_install_guidance

(* ---------- sing-box auto-install (user-consented) ----------
   When a saved/generated config needs sing-box but it is not
   installed, ask (y/n) whether to install it now. Yes installs
   and the caller continues with the saved config; no (or EOF,
   or a non-interactive terminal) prints the manual guidance
   above and stops -- the saved config is kept either way.

   Install route: brew/pacman carry sing-box, so drive them
   (Deps pattern, sudo when needed, command shown). apt/dnf
   default repositories generally do not carry sing-box, so
   there (and with no package manager) download the official
   release binary into the global bin directory instead -- no
   sudo, nothing bundled with opencode-fast itself. *)

let install_prompt =
  "[proxy] sing-box 未安装。是否允许自动安装 sing-box？(y/n) "

type install_plan =
  | Package_manager of string list
  | Download_official

let install_plan ?(path = None) ~euid () =
  match Deps.detect_manager ~path () with
  | Some (Deps.Brew | Deps.Pacman as manager) -> (
      match Deps.install_argv ~path ~euid manager [ "sing-box" ] with
      | Some argv -> Package_manager argv
      | None -> Download_official)
  | _ -> Download_official

(* Official release asset for this platform, e.g.
   sing-box-1.11.0-linux-amd64.tar.gz. *)
let release_asset ~os ~arch ~version =
  let os =
    match String.lowercase_ascii (String.trim os) with
    | "linux" -> Some "linux"
    | "darwin" -> Some "darwin"
    | _ -> None
  in
  let arch =
    match String.lowercase_ascii (String.trim arch) with
    | "x86_64" | "amd64" -> Some "amd64"
    | "aarch64" | "arm64" -> Some "arm64"
    | _ -> None
  in
  match (os, arch) with
  | Some os, Some arch ->
      Some (Printf.sprintf "sing-box-%s-%s-%s" version os arch)
  | _ -> None

(* GitHub latest-release JSON -> version without the leading v. *)
let parse_latest_tag text =
  match Json.parse text with
  | Ok obj -> (
      match Json.find "tag_name" obj with
      | Some (Json.String tag) ->
          let tag = String.trim tag in
          let version =
            if starts_with tag "v" then
              String.sub tag 1 (String.length tag - 1)
            else tag
          in
          if version = "" then None else Some version
      | _ -> None)
  | Error _ -> None

let capture_line argv =
  match argv with
  | [] -> None
  | prog :: _ -> (
      try
        let ic =
          Unix.open_process_args_in prog (Array.of_list argv)
        in
        let line =
          try Some (String.trim (input_line ic))
          with End_of_file -> None
        in
        (match Unix.close_process_in ic with
         | Unix.WEXITED 0 -> line
         | _ -> None)
      with Unix.Unix_error _ -> None)

let download_to url target =
  (* curl first, wget fallback; inherit stderr so progress and
     failures are visible. The URL is a fixed official release
     address, never user input. *)
  let argv =
    if Deps.present "curl" then
      Some [ "curl"; "-fsSL"; "-o"; target; url ]
    else if Deps.present "wget" then
      Some [ "wget"; "-q"; "-O"; target; url ]
    else None
  in
  match argv with
  | None -> false
  | Some argv -> Deps.run_install argv = 0

let download_official () =
  let bin_dir = (Global_paths.current ()).Global_paths.bin in
  let os = Option.value (capture_line [ "uname"; "-s" ]) ~default:"" in
  let arch = Option.value (capture_line [ "uname"; "-m" ]) ~default:"" in
  if not (Deps.present "tar") then
    Error "--proxy: 自动安装需要 tar，请手动安装 sing-box"
  else
    let tmp =
      let base = Filename.temp_file "sing-box-install" "" in
      Sys.remove base;
      Unix.mkdir base 0o700;
      base
    in
    let latest_json = Filename.concat tmp "latest.json" in
    Fun.protect
      ~finally:(fun () ->
        (try Sys.remove latest_json with _ -> ());
        try Unix.rmdir tmp with _ -> ())
      (fun () ->
        if
          not
            (download_to
               "https://api.github.com/repos/SagerNet/sing-box/\
                releases/latest"
               latest_json)
        then
          Error
            "--proxy: 无法查询 sing-box 官方最新版本 (需要 curl \
             或 wget 及网络)，请手动安装"
        else
          let text =
            try
              let ic = open_in latest_json in
              Fun.protect
                ~finally:(fun () -> close_in_noerr ic)
                (fun () -> In_channel.input_all ic)
            with _ -> ""
          in
          match parse_latest_tag text with
          | None ->
              Error "--proxy: 无法解析 sing-box 官方最新版本，请手动安装"
          | Some version -> (
              match release_asset ~os ~arch ~version with
              | None ->
                  Error
                    (Printf.sprintf
                       "--proxy: 无 %s/%s 的 sing-box 官方二进制，\
                        请手动安装"
                       os arch)
              | Some asset ->
                  let tarball = Filename.concat tmp (asset ^ ".tar.gz") in
                  let url =
                    Printf.sprintf
                      "https://github.com/SagerNet/sing-box/\
                       releases/download/v%s/%s.tar.gz"
                      version asset
                  in
                  prerr_endline
                    (Printf.sprintf
                       "[proxy] 正在下载官方 sing-box %s ..." version);
                  if not (download_to url tarball) then
                    Error "--proxy: sing-box 官方二进制下载失败，请手动安装"
                  else begin
                    Global_paths.mkdir_p bin_dir;
                    let code =
                      Deps.run_install
                        [ "tar"; "-xzf"; tarball; "-C"; bin_dir;
                          "--strip-components=1"; asset ^ "/sing-box" ]
                    in
                    (try Sys.remove tarball with _ -> ());
                    let installed = Filename.concat bin_dir "sing-box" in
                    if code = 0 && Sys.file_exists installed then begin
                      (try Unix.chmod installed 0o755 with _ -> ());
                      Ok installed
                    end
                    else
                      Error
                        "--proxy: sing-box 官方二进制解压失败，请手动安装"
                  end))

(* Ok bin when sing-box is (now) available; Error message when
   the user declined or installation failed -- manual guidance
   is printed in both cases, the saved config is untouched. *)
let ensure_sing_box bin =
  match bin with
  | Some bin -> Ok bin
  | None ->
      if not (Unix.isatty Unix.stdin) then begin
        print_install_guidance ();
        Error
          "--proxy: sing-box 未安装 (非交互终端不自动安装)，\
           手动安装后重新运行 --proxy 即可使用已保存的配置"
      end
      else begin
        prerr_string install_prompt;
        flush stderr;
        let answer =
          try Some (input_line stdin) with End_of_file -> None
        in
        if not (Deps.yes_answer answer) then begin
          print_install_guidance ();
          Error
            "--proxy: 已取消自动安装 sing-box，手动安装后重新运行 \
             --proxy 即可使用已保存的配置"
        end
        else
          let installed =
            match install_plan ~euid:(Unix.geteuid ()) () with
            | Package_manager argv ->
                prerr_endline
                  ("[proxy] 正在安装 sing-box: "
                  ^ String.concat " " argv);
                let code = Deps.run_install argv in
                (match find_sing_box () with
                 | Some bin -> Ok bin
                 | None ->
                     Error
                       (Printf.sprintf
                          "--proxy: sing-box 自动安装未成功 \
                           (exit %d)，请手动安装后重新运行 --proxy"
                          code))
            | Download_official -> download_official ()
          in
          match installed with
          | Ok bin ->
              prerr_endline
                "[proxy] sing-box 安装完成，继续使用已保存的配置。";
              Ok bin
          | Error message ->
              print_install_guidance ();
              Error message
      end

(* Start a saved/generated config, offering auto-install first
   when sing-box is missing. *)
let start_saved_config ~bin ~config =
  match port_of_config config with
  | None ->
      Error
        (Printf.sprintf
           "--proxy: no listen_port found in sing-box config %s" config)
  | Some port -> (
      match ensure_sing_box bin with
      | Ok bin -> start_sing_box bin config port
      | Error _ as e -> e)

(* System proxy configuration: the environment sqrequest would
   use for an https target (scheme variable first, ALL_PROXY
   fallback, lowercase first). The value may carry credentials;
   only its host:port is ever printed. *)
let system_proxy_value () =
  let first names =
    List.find_map
      (fun name ->
        match Sys.getenv_opt name with
        | Some value when String.trim value <> "" -> Some (String.trim value)
        | _ -> None)
      names
  in
  match first [ "https_proxy"; "HTTPS_PROXY" ] with
  | Some _ as value -> value
  | None -> (
      match first [ "http_proxy"; "HTTP_PROXY" ] with
      | Some _ as value -> value
      | None -> first [ "all_proxy"; "ALL_PROXY" ])

let system_proxy_present () = system_proxy_value () <> None

let proxy_host_port value =
  let value =
    match scheme_of value with
    | Some _ -> value
    | None -> "http://" ^ value
  in
  let scheme = Option.value (scheme_of value) ~default:"http" in
  let rest =
    String.sub value
      (String.length scheme + 3)
      (String.length value - String.length scheme - 3)
  in
  let authority =
    match String.index_opt rest '/' with
    | Some i -> String.sub rest 0 i
    | None -> rest
  in
  let hostport =
    match String.rindex_opt authority '@' with
    | Some at ->
        String.sub authority (at + 1) (String.length authority - at - 1)
    | None -> authority
  in
  let default_port =
    match scheme with
    | "https" -> 443
    | "socks5" | "socks5h" -> 1080
    | _ -> 80
  in
  if starts_with hostport "[" then
    match String.index_opt hostport ']' with
    | Some close ->
        let host = String.sub hostport 1 (close - 1) in
        let port =
          if close + 2 < String.length hostport && hostport.[close + 1] = ':'
          then
            int_of_string_opt
              (String.sub hostport (close + 2)
                 (String.length hostport - close - 2))
          else Some default_port
        in
        Option.map (fun port -> (host, port)) port
    | None -> None
  else
    match String.rindex_opt hostport ':' with
    | Some i when i > 0 ->
        Option.map
          (fun port -> (String.sub hostport 0 i, port))
          (int_of_string_opt
             (String.sub hostport (i + 1)
                (String.length hostport - i - 1)))
    | _ -> if hostport = "" then None else Some (hostport, default_port)

(* TCP connect only -- no request is sent, no credentials leave
   the machine. *)
let tcp_connectable host port =
  try
    let addr =
      try Unix.inet_addr_of_string host
      with Failure _ -> (Unix.gethostbyname host).Unix.h_addr_list.(0)
    in
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Fun.protect
      ~finally:(fun () -> try Unix.close sock with _ -> ())
      (fun () ->
        Unix.set_nonblock sock;
        try
          Unix.connect sock (Unix.ADDR_INET (addr, port));
          true
        with
        | Unix.Unix_error (Unix.EINPROGRESS, _, _) -> (
            match Unix.select [] [ sock ] [] 2.0 with
            | _, _ :: _, _ -> Unix.getsockopt_error sock = None
            | _ -> false)
        | Unix.Unix_error _ -> false)
  with _ -> false

let system_proxy_connectable () =
  match system_proxy_value () with
  | None -> false
  | Some value -> (
      match proxy_host_port value with
      | Some (host, port) -> tcp_connectable host port
      | None -> false)

let proxy_env_names =
  [ "http_proxy"; "https_proxy"; "all_proxy"; "HTTP_PROXY";
    "HTTPS_PROXY"; "ALL_PROXY" ]

let unset_all_proxy_env () = List.iter unset_env proxy_env_names

(* Residual-config guard, --proxy flow only (user, 2026-12-20:
   no --proxy = no proxy and no proxy checks at all; normal
   entry never calls this). Within a bare --proxy run, proxy
   variables left pointing at a saved config's dead mixed port
   would pose as the system proxy and send the flow down the
   unreachable branch; drop exactly those variables first. A
   running sing-box (port listening) and unrelated proxy
   variables are untouched. Values are never printed (they may
   carry credentials), only the port. *)
let sanitize_residual () =
  match existing_config () with
  | None -> ()
  | Some config -> (
      match port_of_config config with
      | None -> ()
      | Some port ->
          if not (port_listening port) then begin
            let cleared = ref false in
            List.iter
              (fun name ->
                match Sys.getenv_opt name with
                | Some value -> (
                    match proxy_host_port (String.trim value) with
                    | Some (host, p)
                      when p = port
                           && List.mem host
                                [ "127.0.0.1"; "localhost"; "::1" ] ->
                        unset_env name;
                        cleared := true
                    | _ -> ())
                | None -> ())
              proxy_env_names;
            if !cleared then
              prerr_endline
                (Printf.sprintf
                   "[proxy] 已保存的 sing-box 未运行 (127.0.0.1:%d \
                    无监听)，已忽略指向它的残留代理变量。\
                    运行 --proxy 可启动 sing-box。"
                   port)
          end)

let prompt_choice ~default options =
  List.iter
    (fun (key, label) -> prerr_endline (Printf.sprintf "  %s) %s" key label))
    options;
  prerr_string (Printf.sprintf "[proxy] 请选择 [%s] (回车 = %s): "
                  (String.concat "/" (List.map fst options)) default);
  flush stderr;
  match (try Some (input_line stdin) with End_of_file -> None) with
  | None -> default
  | Some line ->
      let line = String.trim line in
      if line = "" then default
      else if List.mem_assoc line options then line
      else default

let prompt_node ~skip_label =
  prerr_string
    (Printf.sprintf
       "[proxy] 输入节点链接 (vless:// vmess:// trojan:// ss:// \
        hysteria2://，或 sing-box outbound JSON)，直接回车%s\n\
        [proxy] (输入不回显): "
       skip_label);
  flush stderr;
  let original =
    try Some (Unix.tcgetattr Unix.stdin) with Unix.Unix_error _ -> None
  in
  (match original with
   | Some term ->
       (try
          Unix.tcsetattr Unix.stdin Unix.TCSANOW
            { term with Unix.c_echo = false }
        with Unix.Unix_error _ -> ())
   | None -> ());
  let line =
    try Some (input_line stdin) with End_of_file -> None
  in
  (match original with
   | Some term ->
       (try Unix.tcsetattr Unix.stdin Unix.TCSANOW term
        with Unix.Unix_error _ -> ());
       prerr_newline ()
   | None -> ());
  match line with
  | None -> None
  | Some line ->
      let line = String.trim line in
      if line = "" then None else Some line

(* Custom input: node link -> generated config (random free
   port) -> start sing-box. Empty input reuses a saved config
   when there is one, else falls back to [on_skip]. *)
let custom_flow ~bin ~existing ~on_skip =
  if existing = None then
    prerr_endline
      (Printf.sprintf "[proxy] 未找到 sing-box 配置 (将保存到 %s)。"
         (config_target ()));
  if not (Unix.isatty Unix.stdin) then begin
    prerr_endline "[proxy] 非交互终端，跳过节点输入。";
    on_skip ()
  end
  else
    match
      prompt_node
        ~skip_label:
          (if existing <> None then "使用已保存的 sing-box 配置"
           else "跳过")
    with
    | None -> (
        match existing with
        | Some config -> start_saved_config ~bin ~config
        | None -> on_skip ())
    | Some node -> (
        match outbound_of_node node with
        | Error message ->
            Error ("--proxy: " ^ message ^ " (node not saved)")
        | Ok outbound -> (
            let port = free_port () in
            let target = config_target () in
            match
              write_config target (config_of_outbound ~port outbound)
            with
            | Error _ as e -> e
            | Ok () -> (
                prerr_endline
                  (Printf.sprintf "[proxy] 配置已保存到 %s。" target);
                (* The exact reported flow: config saved, sing-box
                   missing -> ask whether to install it now and
                   continue with this config. *)
                (match ensure_sing_box bin with
                 | Ok bin -> start_sing_box bin target port
                 | Error _ as e -> e))))

let direct () =
  unset_all_proxy_env ();
  prerr_endline "[proxy] 本次直连 (direct connection)。";
  Ok ()

(* Skipping custom node input must not silently drop a working
   system proxy: direct() unsets every proxy variable, which
   changes the egress address and can turn a working free-model
   setup into a free-usage-limit error (0.1.148 report; the
   --proxy flow is new in 0.1.147, 0.1.146 had no such path).
   Only the unreachable-system-proxy branch forces direct. *)
let skip_flow () =
  if system_proxy_present () then begin
    prerr_endline "[proxy] 跳过自定义节点，保留系统代理配置。";
    Ok ()
  end
  else direct ()

(* Chosen system configuration: verify connectivity first. *)
let system_flow ~bin ~existing =
  let host_port =
    match system_proxy_value () with
    | Some value -> proxy_host_port value
    | None -> None
  in
  (match host_port with
   | Some (host, port) ->
       prerr_endline
         (Printf.sprintf "[proxy] 检查系统代理连通性 %s:%d ..." host port)
   | None -> prerr_endline "[proxy] 检查系统代理连通性 ...");
  if system_proxy_connectable () then begin
    prerr_endline "[proxy] 系统代理连通，使用系统代理配置。";
    Ok ()
  end
  else begin
    prerr_endline "[proxy] 系统代理无法连通 (system proxy unreachable)。";
    if not (Unix.isatty Unix.stdin) then begin
      prerr_endline "[proxy] 非交互终端，改为直连。";
      direct ()
    end
    else
      match
        prompt_choice ~default:"3"
          [ ("1", "继续使用系统代理配置");
            ("2", "自定义输入节点 (sing-box)");
            ("3", "直连") ]
      with
      | "1" ->
          prerr_endline "[proxy] 继续使用系统代理配置。";
          Ok ()
      | "2" -> custom_flow ~bin ~existing ~on_skip:direct
      | _ -> direct ()
  end

(* Bare --proxy flow:
   1. system proxy configured -> choose system / custom;
      system choice is connectivity-checked, unreachable
      offers continue-system / custom input / direct;
   2. no system proxy -> saved sing-box config is reused,
      otherwise custom input (skip = direct);
   3. whenever a saved/generated config needs sing-box but it
      is missing, ensure_sing_box asks (y/n) whether to
      install it now and continue with that config. *)
let apply_auto () =
  (* A dead residual proxy must not pose as the system proxy:
     clear it first so a saved config goes straight to the
     start/install flow instead of the unreachable-system
     branch. *)
  sanitize_residual ();
  let bin = find_sing_box () in
  let existing = existing_config () in
  if system_proxy_present () then
    if not (Unix.isatty Unix.stdin) then system_flow ~bin ~existing
    else begin
      prerr_endline "[proxy] 检测到系统代理配置。";
      match
        prompt_choice ~default:"1"
          [ ("1", "使用系统代理配置");
            ("2", "自定义输入节点 (sing-box)") ]
      with
      | "2" -> custom_flow ~bin ~existing ~on_skip:skip_flow
      | _ -> system_flow ~bin ~existing
    end
  else
    match existing with
    | Some config ->
        if not (Unix.isatty Unix.stdin) then
          start_saved_config ~bin ~config
        else begin
          prerr_endline "[proxy] 检测到已保存的 sing-box 配置。";
          match
            prompt_choice ~default:"1"
              [ ("1", "使用已保存的 sing-box 配置");
                ("2", "自定义输入节点 (sing-box)");
                ("3", "直连 (无代理)") ]
          with
          | "2" -> custom_flow ~bin ~existing ~on_skip:direct
          | "3" -> direct ()
          | _ -> start_saved_config ~bin ~config
        end
    | None -> custom_flow ~bin ~existing ~on_skip:skip_flow

(* Bare --proxy never blocks entry (user, 2026-12-20): dialogue
   for a node or the system proxy; if there is none -- no system
   proxy, no node, sing-box missing/declined, invalid node, or
   start failure -- enter cleanly direct, no error, no residual
   proxy variables. Explicit --proxy <url> still errors on a
   malformed URL the user typed. *)
let apply = function
  | Explicit value -> apply_explicit value
  | Auto -> (
      match apply_auto () with
      | Ok () -> Ok ()
      | Error message ->
          prerr_endline ("[proxy] " ^ message);
          prerr_endline "[proxy] 未启用代理，干净直连进入。";
          direct ())
