(* Generic plugin web upstream extension point (user
   2027-01-01: the core stays clean; a plugin that ships a
   web front-end also ships its backend as its own loopback
   process, and the core only reverse-proxies to it).

   Registration: the plugin's web process writes
   <config>/plugin-web/<id>.json (0600) declaring
     id, upstreamPort, pid, secret,
     prefixes       paths the plugin owns outright
                    (shell + its api; proxied before auth,
                    like the original web UI shell)
     authPrefixes   owned sub-paths that need serve auth
                    (or loopback + the plugin credential)
     gatedPrefixes  shared paths (e.g. /api/) proxied only
                    for loopback or credential-carrying
                    requests; the upstream answers
                    x-plugin-web-fallthrough: 1 for paths it
                    does not own and native routing resumes
     wsPaths        websocket upgrade paths, credential
                    required, spliced raw to the upstream
     rootRedirect   optional path GET / bounces to
     credential     {header, cookie, query, stateFile}:
                    the plugin entry token lives in its own
                    state file (field "token"); presenting
                    it via header/query/cookie marks plugin
                    traffic on gated paths
     tokenExchange  {path, query, cookie}: GET path?token=
                    exchanges a valid entry token for the
                    serve session cookie plus the credential
                    cookie and redirects to the clean path;
                    a loopback GET without a token bounces
                    through the same exchange (local
                    no-password entry)
   No registration file (plugin off / never started) means
   zero presence: every decision is No_match and native
   routing is byte-for-byte unchanged. A registration whose
   pid is dead or whose upstream refuses connections is
   treated the same way (the plugin launcher self-heals on
   its next on/status).

   The upstream calls back into the host /api surface over
   HTTP with header x-plugin-web-dispatch: <secret>; the
   secret only exists in the 0600 registration file, so
   dispatch requests skip the proxy (no loop) and count as
   authorized (the plugin already runs as the user). The
   same secret gates the generic host queries under
   /__plugin-web/ (token prices, host metrics, info,
   session kill-foreign / refresh) so plugin backends never
   copy host logic. Proxied requests
   carry x-plugin-web-secret (upstream rejects direct
   loopback callers without it), x-plugin-web-loopback,
   x-plugin-web-authorized and x-plugin-web-host-port;
   client-sent copies of every x-plugin-web-* header are
   stripped before proxying and never trusted inbound. *)

type credential = {
  cred_header : string;
  cred_cookie : string;
  cred_query : string;
  cred_state_file : string;
}

type token_exchange = {
  exchange_path : string;
  exchange_query : string;
  exchange_cookie : string;
}

type entry = {
  id : string;
  enabled : bool;
  upstream_port : int;
  pid : int option;
  secret : string;
  prefixes : string list;
  auth_prefixes : string list;
  gated_prefixes : string list;
  ws_paths : string list;
  root_redirect : string option;
  credential : credential option;
  token_exchange : token_exchange option;
}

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

let registry_dir () = Filename.concat (config_dir ()) "plugin-web"

let read_file path =
  try
    let ic = open_in_bin path in
    let len = in_channel_length ic in
    let buf = Bytes.create len in
    really_input ic buf 0 len;
    close_in ic;
    Some (Bytes.to_string buf)
  with _ -> None

let str_field name json =
  match Json.find name json with
  | Some (Json.String value) -> Some value
  | _ -> None

let str_list_field name json =
  match Json.find name json with
  | Some (Json.Array items) ->
      List.filter_map
        (function Json.String value -> Some value | _ -> None)
        items
  | _ -> []

let valid_prefix path =
  String.length path >= 1 && path.[0] = '/'

let entry_of_json json =
  let enabled =
    match Json.find "enabled" json with
    | Some (Json.Bool false) -> false
    | _ -> true
  in
  match
    ( str_field "id" json,
      Option.bind (Json.find "upstreamPort" json) Json.as_int,
      str_field "secret" json )
  with
  | Some id, Some port, Some secret
    when id <> ""
         && ((enabled && port >= 1 && port <= 65535
              && String.length secret >= 16)
            || not enabled) ->
      let credential =
        match Json.find "credential" json with
        | Some cred -> (
            match
              ( str_field "header" cred,
                str_field "cookie" cred,
                str_field "query" cred,
                str_field "stateFile" cred )
            with
            | Some h, Some c, Some q, Some f ->
                Some
                  {
                    cred_header = String.lowercase_ascii h;
                    cred_cookie = c;
                    cred_query = q;
                    cred_state_file = f;
                  }
            | _ -> None)
        | None -> None
      in
      let token_exchange =
        match Json.find "tokenExchange" json with
        | Some exch -> (
            match
              ( str_field "path" exch,
                str_field "query" exch,
                str_field "cookie" exch )
            with
            | Some p, Some q, Some c when valid_prefix p ->
                Some
                  {
                    exchange_path = p;
                    exchange_query = q;
                    exchange_cookie = c;
                  }
            | _ -> None)
        | None -> None
      in
      Some
        {
          id;
          enabled;
          upstream_port = port;
          pid = Option.bind (Json.find "pid" json) Json.as_int;
          secret;
          prefixes =
            List.filter valid_prefix (str_list_field "prefixes" json);
          auth_prefixes =
            List.filter valid_prefix
              (str_list_field "authPrefixes" json);
          gated_prefixes =
            List.filter valid_prefix
              (str_list_field "gatedPrefixes" json);
          ws_paths =
            List.filter valid_prefix (str_list_field "wsPaths" json);
          root_redirect =
            (match str_field "rootRedirect" json with
             | Some path when valid_prefix path -> Some path
             | _ -> None);
          credential;
          token_exchange;
        }
  | _ -> None

let pid_alive = function
  | None -> true
  | Some pid ->
      if Sys.os_type = "Win32" then true
      else
        try
          Unix.kill pid 0;
          true
        with
        | Unix.Unix_error (Unix.ESRCH, _, _) -> false
        | _ -> true

(* Registry reads are cached briefly: decide runs on every
   serve request, the directory holds one small file per
   web plugin, and on/off must take effect within a blink. *)
let cache : (float * entry list) ref = ref (0., [])
let cache_lock = Mutex.create ()

let entries () =
  let now = Unix.gettimeofday () in
  Mutex.lock cache_lock;
  let cached_at, cached = !cache in
  if now -. cached_at < 0.25 then begin
    Mutex.unlock cache_lock;
    cached
  end
  else begin
    let loaded =
      try
        Sys.readdir (registry_dir ()) |> Array.to_list
        |> List.filter (fun name ->
               Filename.check_suffix name ".json")
        |> List.filter_map (fun name ->
               match
                 read_file (Filename.concat (registry_dir ()) name)
               with
               | Some text -> (
                   match Json.parse text with
                   | Ok json -> entry_of_json json
                   | Error _ -> None)
               | None -> None)
        |> List.filter (fun entry ->
                   (not entry.enabled) || pid_alive entry.pid)
      with _ -> []
    in
    cache := (now, loaded);
    Mutex.unlock cache_lock;
    loaded
  end

let starts_with prefix path =
  String.length path >= String.length prefix
  && String.sub path 0 (String.length prefix) = prefix

let under_prefix prefix path =
  path = prefix
  || starts_with
       (if
          String.length prefix > 1
          && prefix.[String.length prefix - 1] = '/'
        then prefix
        else prefix ^ "/")
       path

let ct_equal a b =
  let la = String.length a and lb = String.length b in
  let diff = ref (la lxor lb) in
  for i = 0 to max la lb - 1 do
    let ca = if i < la then Char.code a.[i] else 0 in
    let cb = if i < lb then Char.code b.[i] else 0 in
    diff := !diff lor (ca lxor cb)
  done;
  !diff = 0

let state_token entry =
  match entry.credential with
  | None -> None
  | Some cred -> (
      (* stateFile is a plain file name in the config dir;
         never let a registration point outside it *)
      if String.contains cred.cred_state_file '/' then None
      else
        match
          read_file
            (Filename.concat (config_dir ()) cred.cred_state_file)
        with
        | Some text -> (
            match Json.parse text with
            | Ok json -> (
                match Json.find "token" json with
                | Some (Json.String token)
                  when String.length token >= 16 ->
                    Some token
                | _ -> None)
            | Error _ -> None)
        | None -> None)

let credential_ok entry ~headers ~query =
  match (entry.credential, state_token entry) with
  | Some cred, Some expected ->
      let matches candidate = ct_equal candidate expected in
      (match List.assoc_opt cred.cred_header headers with
       | Some value -> matches value
       | None -> false)
      || (match List.assoc_opt cred.cred_query query with
          | Some value -> matches value
          | None -> false)
      || (match List.assoc_opt "cookie" headers with
          | Some cookie ->
              String.split_on_char ';' cookie
              |> List.exists (fun part ->
                     let part = String.trim part in
                     match String.index_opt part '=' with
                     | Some i ->
                         String.sub part 0 i = cred.cred_cookie
                         && matches
                              (String.sub part (i + 1)
                                 (String.length part - i - 1))
                     | None -> false)
          | None -> false)
  | _ -> false

let dispatch_secret_ok ~headers =
  match List.assoc_opt "x-plugin-web-dispatch" headers with
  | Some secret when String.length secret >= 16 ->
      List.exists
        (fun entry -> entry.enabled && ct_equal secret entry.secret)
        (entries ())
  | _ -> false

type decision =
  | No_match
  | Not_found
  | Unauthorized
  | Root_redirect of entry * string
  | Token_exchange of entry * string
  | Loopback_entry of entry * string
  | Proxy_prefix of entry
  | Proxy_gated of entry

let decide ~method_ ~path ~query ~headers ~loopback ~authorized
    ~site_rejected =
  let registered = entries () in
  if registered = [] then No_match
  else if
    List.exists
      (fun entry ->
        (not entry.enabled)
        && List.exists
             (fun prefix -> under_prefix prefix path)
             entry.prefixes)
      registered
    && not
         (List.exists
            (fun entry ->
              entry.enabled
              && List.exists
                   (fun prefix -> under_prefix prefix path)
                   entry.prefixes)
            registered)
  then
    (* plugin turned off: its owned prefixes answer 404
       (zero presence), never the native web shell *)
    Not_found
  else
    let registered =
      List.filter (fun entry -> entry.enabled) registered
    in
    let get_like = method_ = "GET" || method_ = "HEAD" in
    let find_map f = List.find_map f registered in
    let root =
      if get_like && path = "/" then
        find_map (fun entry ->
            match entry.root_redirect with
            | None -> None
            | Some target ->
                let location =
                  match
                    ( entry.token_exchange,
                      Option.bind entry.token_exchange (fun exch ->
                          List.assoc_opt exch.exchange_query query) )
                  with
                  | Some exch, Some token ->
                      target ^ "?" ^ exch.exchange_query ^ "=" ^ token
                  | _ ->
                      if loopback then
                        match
                          (entry.token_exchange, state_token entry)
                        with
                        | Some exch, Some token ->
                            target ^ "?" ^ exch.exchange_query ^ "="
                            ^ token
                        | _ -> target
                      else target
                in
                Some (Root_redirect (entry, location)))
      else None
    in
    match root with
    | Some decision -> decision
    | None -> (
        let exchange =
          if get_like then
            find_map (fun entry ->
                match entry.token_exchange with
                | Some exch
                  when path = exch.exchange_path
                       || path = exch.exchange_path ^ "/" -> (
                    match
                      ( List.assoc_opt exch.exchange_query query,
                        state_token entry )
                    with
                    | Some token, Some expected
                      when ct_equal token expected ->
                        Some (Token_exchange (entry, token))
                    | _ ->
                        if loopback && not authorized then
                          match state_token entry with
                          | Some token ->
                              Some
                                (Loopback_entry
                                   ( entry,
                                     exch.exchange_path ^ "?"
                                     ^ exch.exchange_query ^ "="
                                     ^ token ))
                          | None -> None
                        else None)
                | _ -> None)
          else None
        in
        match exchange with
        | Some decision -> decision
        | None -> (
            let prefix_entry =
              find_map (fun entry ->
                  if
                    List.exists
                      (fun prefix -> under_prefix prefix path)
                      entry.prefixes
                  then Some entry
                  else None)
            in
            match prefix_entry with
            | Some entry ->
                if
                  List.exists
                    (fun prefix -> starts_with prefix path)
                    entry.auth_prefixes
                  && not authorized
                  && not
                       (loopback
                       && credential_ok entry ~headers ~query)
                then Unauthorized
                else Proxy_prefix entry
            | None -> (
                match
                  find_map (fun entry ->
                      if
                        List.exists
                          (fun prefix -> starts_with prefix path)
                          entry.gated_prefixes
                        && (loopback
                           || credential_ok entry ~headers ~query)
                        && not site_rejected
                      then Some entry
                      else None)
                with
                | Some entry -> Proxy_gated entry
                | None -> No_match)))

(* Cheap pre-check for the serve loop: proxied requests run
   outside handler_mutex because the upstream calls back
   into /api (dispatch) while the proxy waits. *)
let would_proxy ~method_ ~path ~query ~headers ~loopback =
  match
    decide ~method_ ~path ~query ~headers ~loopback
      ~authorized:true ~site_rejected:false
  with
  | Proxy_prefix _ | Proxy_gated _ -> true
  | _ -> false

let ws_entry ~path ~query ~headers ~site_rejected =
  if site_rejected then None
  else
    List.find_opt
      (fun entry ->
        entry.enabled && List.mem path entry.ws_paths
        && credential_ok entry ~headers ~query)
      (entries ())

(* --- upstream HTTP client --- *)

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

let connect_upstream entry =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  (try
     Unix.setsockopt_float sock Unix.SO_RCVTIMEO 300.;
     Unix.setsockopt_float sock Unix.SO_SNDTIMEO 60.;
     Unix.connect sock
       (Unix.ADDR_INET (Unix.inet_addr_loopback, entry.upstream_port));
     Some sock
   with _ ->
     (try Unix.close sock with _ -> ());
     None)

let forward_headers entry ~headers ~loopback ~authorized ~host_port =
  let drop name =
    List.mem name
      [
        "host";
        "connection";
        "content-length";
        "transfer-encoding";
        "expect";
        (* Server-set pseudo headers stay host-side (par811):
           the upstream sees the client's real headers plus
           the injected x-plugin-web- trust names below, never
           the host's internal markers. *)
        "x-ococ-remote-loopback";
        "x-raw-path";
        "x-http-version";
        "x-original-method";
        "x-expect-unread";
        "x-no-content-length";
        "x-no-compress";
        "x-chunked";
        "x-preflight";
        "x-connection-close-first";
      ]
    || starts_with "x-plugin-web-" name
  in
  List.filter (fun (name, _) -> not (drop name)) headers
  @ [
      ("x-plugin-web-secret", entry.secret);
      ("x-plugin-web-loopback", if loopback then "1" else "0");
      ("x-plugin-web-authorized", if authorized then "1" else "0");
    ]
  @ (match host_port with
     | Some port -> [ ("x-plugin-web-host-port", string_of_int port) ]
     | None -> [])

type proxy_result =
  | Response of int * (string * string) list * string
  | Fallthrough
  | Upstream_down

let read_until sock marker limit =
  let buf = Buffer.create 4096 in
  let chunk = Bytes.create 16384 in
  let marker_len = String.length marker in
  let rec find_from i =
    let text = Buffer.contents buf in
    let rec scan j =
      if j + marker_len > String.length text then None
      else if String.sub text j marker_len = marker then Some j
      else scan (j + 1)
    in
    match scan i with
    | Some _ as hit -> hit
    | None ->
        if Buffer.length buf > limit then None
        else
          let n = Unix.read sock chunk 0 (Bytes.length chunk) in
          if n = 0 then None
          else begin
            Buffer.add_subbytes buf chunk 0 n;
            find_from (max 0 (Buffer.length buf - n - marker_len))
          end
  in
  match find_from 0 with
  | None -> None
  | Some index ->
      let text = Buffer.contents buf in
      Some
        ( String.sub text 0 index,
          String.sub text (index + marker_len)
            (String.length text - index - marker_len) )

let read_exact sock initial count =
  let buf = Buffer.create (max 4096 count) in
  Buffer.add_string buf initial;
  let chunk = Bytes.create 65536 in
  while Buffer.length buf < count do
    let want = min (Bytes.length chunk) (count - Buffer.length buf) in
    let n = Unix.read sock chunk 0 want in
    if n = 0 then raise End_of_file;
    Buffer.add_subbytes buf chunk 0 n
  done;
  String.sub (Buffer.contents buf) 0 count

let read_to_eof sock initial =
  let buf = Buffer.create 4096 in
  Buffer.add_string buf initial;
  let chunk = Bytes.create 65536 in
  let rec go () =
    let n = Unix.read sock chunk 0 (Bytes.length chunk) in
    if n > 0 then begin
      Buffer.add_subbytes buf chunk 0 n;
      go ()
    end
  in
  (try go () with _ -> ());
  Buffer.contents buf

let read_chunked sock initial =
  let pending = ref initial in
  let fill () =
    let chunk = Bytes.create 65536 in
    let n = Unix.read sock chunk 0 (Bytes.length chunk) in
    if n = 0 then raise End_of_file;
    pending := !pending ^ Bytes.sub_string chunk 0 n
  in
  let read_line () =
    let rec go () =
      let text = !pending in
      let rec scan i =
        if i + 1 >= String.length text then None
        else if text.[i] = '\r' && text.[i + 1] = '\n' then Some i
        else scan (i + 1)
      in
      match scan 0 with
      | Some i ->
          let line = String.sub text 0 i in
          pending :=
            String.sub text (i + 2) (String.length text - i - 2);
          line
      | None ->
          fill ();
          go ()
    in
    go ()
  in
  let read_count count =
    while String.length !pending < count do
      fill ()
    done;
    let text = String.sub !pending 0 count in
    pending :=
      String.sub !pending count (String.length !pending - count);
    text
  in
  let buf = Buffer.create 4096 in
  let rec go () =
    let size_text = read_line () in
    let size =
      match String.index_opt size_text ';' with
      | Some i -> String.sub size_text 0 i
      | None -> size_text
    in
    match int_of_string_opt ("0x" ^ String.trim size) with
    | Some 0 -> Buffer.contents buf
    | Some size when size > 0 ->
        Buffer.add_string buf (read_count size);
        ignore (read_count 2);
        go ()
    | _ -> raise End_of_file
  in
  go ()

let parse_head head =
  match String.split_on_char '\n' head with
  | [] -> None
  | status_line :: lines ->
      let status =
        let parts =
          String.split_on_char ' ' (String.trim status_line)
          |> List.filter (fun part -> part <> "")
        in
        match parts with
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

let proxy entry ~method_ ~path ~query ~headers ~body ~loopback
    ~authorized ~host_port =
  match connect_upstream entry with
  | None -> Upstream_down
  | Some sock -> (
      try
        let forwarded =
          forward_headers entry ~headers ~loopback ~authorized
            ~host_port
        in
        let request_head =
          Printf.sprintf "%s %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n"
            method_
            (target_of ~path ~query)
            entry.upstream_port
          ^ String.concat ""
              (List.map
                 (fun (name, value) -> name ^ ": " ^ value ^ "\r\n")
                 forwarded)
          ^ Printf.sprintf
              "Content-Length: %d\r\nConnection: close\r\n\r\n"
              (String.length body)
        in
        write_all sock request_head;
        if body <> "" then write_all sock body;
        let result =
          match read_until sock "\r\n\r\n" (1024 * 1024) with
          | None -> Upstream_down
          | Some (head, rest) -> (
              match parse_head head with
              | None -> Upstream_down
              | Some (status, response_headers) ->
                  if
                    List.assoc_opt "x-plugin-web-fallthrough"
                      response_headers
                    = Some "1"
                  then Fallthrough
                  else
                    let body =
                      match
                        List.assoc_opt "transfer-encoding"
                          response_headers
                      with
                      | Some encoding
                        when String.lowercase_ascii encoding
                             = "chunked" ->
                          read_chunked sock rest
                      | _ -> (
                          match
                            Option.bind
                              (List.assoc_opt "content-length"
                                 response_headers)
                              int_of_string_opt
                          with
                          | Some count -> read_exact sock rest count
                          | None -> read_to_eof sock rest)
                    in
                    let kept =
                      List.filter
                        (fun (name, _) ->
                          not
                            (List.mem name
                               [
                                 "content-length";
                                 "connection";
                                 "transfer-encoding";
                                 "x-plugin-web-fallthrough";
                               ]))
                        response_headers
                    in
                    Response (status, kept, body))
        in
        (try Unix.close sock with _ -> ());
        result
      with _ ->
        (try Unix.close sock with _ -> ());
        Upstream_down)

(* Websocket upgrade splice: forward the upgrade to the
   upstream, relay its handshake response, then copy raw
   bytes both ways until either side closes. Runs on the
   connection's own thread; frames are the upstream's
   business, the core never parses them. *)
let splice_ws entry ~path ~query ~headers ~loopback ~host_port client =
  match connect_upstream entry with
  | None -> false
  | Some upstream -> (
      try
        let forwarded =
          forward_headers entry ~headers ~loopback ~authorized:true
            ~host_port
        in
        let request_head =
          Printf.sprintf "GET %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n"
            (target_of ~path ~query)
            entry.upstream_port
          ^ String.concat ""
              (List.map
                 (fun (name, value) -> name ^ ": " ^ value ^ "\r\n")
                 forwarded)
          ^ "\r\n"
        in
        write_all upstream request_head;
        (match read_until upstream "\r\n\r\n" (64 * 1024) with
         | None -> raise End_of_file
         | Some (head, rest) ->
             write_all client (head ^ "\r\n\r\n");
             if rest <> "" then write_all client rest;
             let is_upgrade =
               match parse_head head with
               | Some (101, _) -> true
               | _ -> false
             in
             if is_upgrade then begin
               Unix.set_nonblock client;
               Unix.set_nonblock upstream;
               let chunk = Bytes.create 65536 in
               let copy from_fd to_fd =
                 match Unix.read from_fd chunk 0 (Bytes.length chunk) with
                 | 0 -> `Closed
                 | n ->
                     let rec send offset =
                       if offset < n then
                         match
                           Unix.write to_fd chunk offset (n - offset)
                         with
                         | written -> send (offset + written)
                         | exception
                             Unix.Unix_error
                               ((Unix.EAGAIN | Unix.EWOULDBLOCK), _, _)
                           ->
                             ignore (Unix.select [] [ to_fd ] [] 5.);
                             send offset
                     in
                     send 0;
                     `Open
                 | exception
                     Unix.Unix_error
                       ((Unix.EAGAIN | Unix.EWOULDBLOCK), _, _) ->
                     `Open
                 | exception _ -> `Closed
               in
               let rec loop () =
                 let readable, _, _ =
                   try
                     Unix.select [ client; upstream ] [] [] 30.
                   with Unix.Unix_error (Unix.EINTR, _, _) ->
                     ([], [], [])
                 in
                 let closed =
                   List.exists
                     (fun fd ->
                       let peer =
                         if fd = client then upstream else client
                       in
                       copy fd peer = `Closed)
                     readable
                 in
                 if not closed then loop ()
               in
               loop ()
             end);
        (try Unix.close upstream with _ -> ());
        true
      with _ ->
        (try Unix.close upstream with _ -> ());
        false)

(* --- generic host queries (dispatch secret required) --- *)

let num value = Json.Number (Printf.sprintf "%g" value)

let opt_num = function Some value -> num value | None -> Json.Null

let rates_json (rates : Token_price.rates) =
  Json.Object
    [
      ("input", num rates.input);
      ("output", num rates.output);
      ("cacheRead", num rates.cache_read);
      ("cacheWrite", num rates.cache_write);
    ]

let token_prices_json () =
  let store = Token_price.load_cached () in
  Json.Object
    [
      ( "entries",
        Json.Array
          (List.map
             (fun (name, (price : Token_price.price)) ->
               Json.Object
                 [
                   ("key", Json.String name);
                   ( "normalized",
                     Json.String
                       (Token_price.normalize_model_name name) );
                   ( "normalizedSuffix",
                     Json.String
                       (Token_price.normalize_model_name
                          (Token_price.model_suffix name)) );
                   ("currency", Json.String (Token_price.currency_code price.currency));
                   ("base", rates_json price.base);
                   ( "tier",
                     match price.tier with
                     | None -> Json.Null
                     | Some (threshold, rates) ->
                         Json.Array [ num threshold; rates_json rates ] );
                   ( "source",
                     Json.String
                       (match price.source with
                        | Token_price.Manual -> "manual"
                        | Token_price.Openrouter -> "openrouter") );
                 ])
             store) );
    ]

let host_metrics_json () =
  let m = Host_metrics.sample () in
  Json.Object
    [
      ("timestampMs", num m.timestamp_ms);
      ("cpuPercent", opt_num m.cpu_percent);
      ( "cores",
        match m.cores with
        | Some n -> Json.Number (string_of_int n)
        | None -> Json.Null );
      ( "cpuModel",
        match m.cpu_model with
        | Some model -> Json.String model
        | None -> Json.Null );
      ( "loadAvg",
        match m.load_avg with
        | Some (a, b, c) -> Json.Array [ num a; num b; num c ]
        | None -> Json.Null );
      ("memTotal", opt_num m.mem_total);
      ("memFree", opt_num m.mem_free);
      ("memUsed", opt_num m.mem_used);
      ("memPercent", opt_num m.mem_percent);
      ("swapTotal", opt_num m.swap_total);
      ("swapUsed", opt_num m.swap_used);
      ("diskTotal", opt_num m.disk_total);
      ("diskFree", opt_num m.disk_free);
      ("diskUsed", opt_num m.disk_used);
      ("diskPercent", opt_num m.disk_percent);
      ("diskMount", Json.String m.disk_mount);
      ( "hostname",
        match m.hostname with
        | Some name -> Json.String name
        | None -> Json.Null );
      ("platform", Json.String m.platform);
      ("arch", Json.String m.arch);
      ("uptimeSec", opt_num m.uptime_sec);
      ("appCpuPercent", opt_num m.app_cpu_percent);
      ("appRss", opt_num m.app_rss);
    ]

(* Registered by the serve wiring (Server_events.serve_fd):
   refresh this process's cached copy of a session another
   process wrote through the same store (a plugin terminal's
   TUI child exiting is the standing case). Returns the
   outcome word Session_store.refresh_external produced
   ("forgotten" / "reloaded" / "not-cached" / "active" /
   "kept"). Unregistered (no serve store in this process)
   answers 503 so the plugin never mistakes silence for a
   refresh. *)
let session_refresh_hook : (string -> string) option ref = ref None

let generic_query ~method_ ~path ~body =
  match (method_, path) with
  | "GET", "/__plugin-web/token-prices" ->
      Some (200, token_prices_json ())
  | "GET", "/__plugin-web/host-metrics" ->
      Some (200, host_metrics_json ())
  | "GET", "/__plugin-web/info" ->
      Some
        ( 200,
          Json.Object
            [
              ("internalVersion", Json.String Internal_version.value);
              ( "webContainer",
                Json.Bool (Image_web_preview.is_web_container ()) );
            ] )
  | "POST", "/__plugin-web/normalize" -> (
      match Json.parse body with
      | Ok json ->
          let names =
            match Json.find "names" json with
            | Some (Json.Array items) ->
                List.filter_map
                  (function
                    | Json.String name -> Some name | _ -> None)
                  items
            | _ -> []
          in
          Some
            ( 200,
              Json.Object
                [
                  ( "normalized",
                    Json.Array
                      (List.map
                         (fun name ->
                           Json.String
                             (Token_price.normalize_model_name name))
                         names) );
                ] )
      | Error _ -> Some (400, Json.Object []))
    | "POST", "/__plugin-web/session/kill-foreign" -> (
      match Json.parse body with
      | Ok json -> (
          match Json.find "sessionID" json with
          | Some (Json.String session_id) ->
              let outcome, pid =
                match Session_claim.kill_foreign session_id with
                | Session_claim.No_foreign -> ("none", None)
                | Session_claim.Owned_by_self -> ("self", None)
                | Session_claim.Released_cooperative pid ->
                    ("cooperative", Some pid)
                | Session_claim.Released_term pid ->
                    ("term", Some pid)
                | Session_claim.Failed message ->
                    ("failed:" ^ message, None)
              in
              Some
                ( 200,
                  Json.Object
                    ([ ("outcome", Json.String outcome) ]
                    @
                    match pid with
                    | Some pid ->
                        [ ("pid", Json.Number (string_of_int pid)) ]
                    | None -> []) )
          | _ -> Some (400, Json.Object []))
      | Error _ -> Some (400, Json.Object []))
  | "POST", "/__plugin-web/session/refresh" -> (
      match Json.parse body with
      | Ok json -> (
          match Json.find "sessionID" json with
          | Some (Json.String session_id) when session_id <> "" -> (
              match !session_refresh_hook with
              | Some refresh ->
                  Some
                    ( 200,
                      Json.Object
                        [ ( "outcome",
                            Json.String (refresh session_id) ) ] )
              | None ->
                  Some
                    ( 503,
                      Json.Object
                        [ ("outcome", Json.String "no-host-store") ] ))
          | _ -> Some (400, Json.Object []))
      | Error _ -> Some (400, Json.Object []))
  | _ -> None
