(* singbox-rotate server plugin (breaklimit branch):
   - Reads sibling .env (next to executable, falling back to cwd).
   - proxy/resolve hook: resolves a direct proxy URL, or starts a
     local sing-box mixed inbound with urltest + selector ("pool")
     + clash_api after probing every node. Probing measures each
     node's latency (up to VPN_SPEED_TRIES tries, best result wins),
     drops dead nodes, sorts survivors fastest-first, prints the
     node list to stderr and selects the fastest node. Returns
     {"proxy": "..."}.
   - session/retry hook: when the upstream answers a free-limit
     refusal (FreeUsageLimitError / 429), switches the "pool"
     selector to the next node in speed order and sets
     decision.retry = true. The chain is walked once per turn:
     a node that already answered free-limit in this turn is not
     reused, and when the chain is exhausted the error settles
     (the host's free-limit notice / Go upsell shows). No
     wrap-around, no retry after any output was shown. *)

open Plugin_sdk

(* ---------- string / list helpers ---------- *)

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let contains_sub s sub =
  let ls = String.length s and lsub = String.length sub in
  if lsub = 0 then true
  else if lsub > ls then false
  else
    let rec go i =
      if i + lsub > ls then false
      else if String.sub s i lsub = sub then true
      else go (i + 1)
    in
    go 0

let contains_ci s sub =
  contains_sub (String.lowercase_ascii s) (String.lowercase_ascii sub)

let split_multi sep_chars s =
  let buf = Buffer.create 32 in
  let acc = ref [] in
  let flush () =
    let item = String.trim (Buffer.contents buf) in
    Buffer.clear buf;
    if item <> "" then acc := item :: !acc
  in
  String.iter
    (fun c -> if String.contains sep_chars c then flush () else Buffer.add_char buf c)
    s;
  flush ();
  List.rev !acc

let dedup_strings items =
  let seen = Hashtbl.create 16 in
  List.filter
    (fun s ->
      if Hashtbl.mem seen s then false
      else begin
        Hashtbl.add seen s ();
        true
      end)
    items

let read_file path =
  try
    let ic = open_in path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> Some (In_channel.input_all ic))
  with _ -> None

let write_file_0600 path text =
  try
    let dir = Filename.dirname path in
    let rec mkdir_p d =
      if d = "" || d = "." || d = "/" then ()
      else if Sys.file_exists d then ()
      else begin
        mkdir_p (Filename.dirname d);
        try Unix.mkdir d 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
      end
    in
    mkdir_p dir;
    let fd =
      Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
    in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        (try Unix.fchmod fd 0o600 with _ -> ());
        let rec write_all off =
          if off < String.length text then
            let n = Unix.write_substring fd text off (String.length text - off) in
            write_all (off + n)
        in
        write_all 0);
    true
  with _ -> false

let state_dir () =
  let base =
    match Sys.getenv_opt "XDG_STATE_HOME" with
    | Some d when String.trim d <> "" -> String.trim d
    | _ -> (
        match Sys.getenv_opt "HOME" with
        | Some h when String.trim h <> "" ->
            Filename.concat (Filename.concat h ".local") "state"
        | _ -> "/tmp")
  in
  Filename.concat (Filename.concat base "opencode") "singbox-rotate"

let exe_dir () =
  try Filename.dirname (Unix.realpath Sys.executable_name)
  with _ -> Filename.dirname Sys.executable_name

(* ---------- .env config ---------- *)

type cfg = {
  sub_urls : string list;
  nodes : string list;
  (* Subscription column for the status table: one group name per
     subscription URL (VPN_SUB_GROUPS, comma separated, in order),
     defaulting to 订阅分组1, 订阅分组2, ... when unset. *)
  sub_groups : string list;
  (* Region codes never used for switching (VPN_EXCLUDE_REGIONS,
     comma separated, e.g. "HK,CN"). Nodes from these regions stay
     listed but are marked unavailable. *)
  exclude_regions : string list;
  (* Region codes sorted first (VPN_PREFER_REGIONS, default "US"),
     in the listed order; everything else follows by latency. *)
  prefer_regions : string list;
  port : int;
  api_port : int;
  rotate_status : int list;
  rotate_keywords : string list;
  cooldown_s : float;
  max_retry : int;
  auto_install : bool;
  singbox_url : string option;
  (* Startup probe: per-node latency tries (best wins) and the
     per-try delay-test timeout in seconds. *)
  speed_tries : int;
  speed_timeout_s : float;
  (* Parallel delay tests at startup (VPN_PROBE_WORKERS, default 8);
     big subscriptions have hundreds of nodes. *)
  probe_workers : int;
  (* Above this many nodes, skip probing entirely and use them as
     they are (VPN_PROBE_THRESHOLD, default 100; 0 = always probe). *)
  probe_threshold : int;
  (* Throughput sample through the mixed proxy for the N fastest
     nodes only (0 disables), bounded by [speedtest_timeout_s]. *)
  speedtest_top : int;
  speedtest_url : string;
  speedtest_timeout_s : float;
}

let strip_quotes s =
  let n = String.length s in
  if n >= 2 && ((s.[0] = '"' && s.[n - 1] = '"') || (s.[0] = '\'' && s.[n - 1] = '\''))
  then String.sub s 1 (n - 2)
  else s

let load_env_pairs () =
  let candidates =
    [ Filename.concat (exe_dir ()) ".env"; Filename.concat (Sys.getcwd ()) ".env" ]
  in
  match List.find_map read_file candidates with
  | None -> None
  | Some text ->
      let tbl = Hashtbl.create 16 in
      String.split_on_char '\n' text
      |> List.iter (fun raw ->
             let line = String.trim raw in
             if line <> "" && line.[0] <> '#' then
               match String.index_opt line '=' with
               | None -> ()
               | Some i ->
                   let k = String.trim (String.sub line 0 i) in
                   let v =
                     String.trim (String.sub line (i + 1) (String.length line - i - 1))
                     |> strip_quotes
                   in
                   if k <> "" then Hashtbl.replace tbl k v);
      Some tbl

let get_opt tbl k =
  match Hashtbl.find_opt tbl k with
  | Some v when String.trim v <> "" -> Some (String.trim v)
  | _ -> None

let get_int tbl k default =
  match Option.bind (get_opt tbl k) int_of_string_opt with
  | Some v when v > 0 -> v
  | _ -> default

let load_cfg () =
  match load_env_pairs () with
  | None -> None
  | Some tbl ->
      let sub_urls =
        match get_opt tbl "VPN_SUB_URLS" with
        | Some v -> split_multi ",;" v
        | None -> []
      in
      let nodes =
        match get_opt tbl "VPN_NODES" with
        | Some v -> split_multi ",;\n" v
        | None -> []
      in
      let rotate_status =
        match get_opt tbl "VPN_ROTATE_STATUS" with
        | Some v -> List.filter_map int_of_string_opt (split_multi ",;" v)
        | None -> [ 429 ]
      in
      let rotate_keywords =
        match get_opt tbl "VPN_ROTATE_KEYWORDS" with
        | Some v -> split_multi ",;" v
        | None ->
            [
              "FreeUsageLimitError";
              "Free usage limit reached";
              "used today's free messages";
              "not available in your country";
            ]
      in
      let auto_install =
        match get_opt tbl "VPN_AUTO_INSTALL_SINGBOX" with
        | Some ("1" | "true" | "TRUE" | "yes") -> true
        | _ -> false
      in
      let sub_groups =
        match get_opt tbl "VPN_SUB_GROUPS" with
        | Some v -> split_multi ",;" v
        | None -> []
      in
      let exclude_regions =
        match get_opt tbl "VPN_EXCLUDE_REGIONS" with
        | Some v ->
            List.map String.uppercase_ascii (split_multi ",;" v)
        | None -> [ "HK" ]
      in
      let prefer_regions =
        match get_opt tbl "VPN_PREFER_REGIONS" with
        | Some v ->
            List.map String.uppercase_ascii (split_multi ",;" v)
        | None -> [ "US" ]
      in
      Some
        {
          sub_urls;
          nodes;
          sub_groups;
          exclude_regions;
          prefer_regions;
          port = get_int tbl "VPN_PORT" 10808;
          api_port = get_int tbl "VPN_API_PORT" 9090;
          rotate_status;
          rotate_keywords;
          cooldown_s = float_of_int (get_int tbl "VPN_ROTATE_COOLDOWN" 3);
          max_retry = get_int tbl "VPN_ROTATE_MAX_RETRY" 10;
          auto_install;
          singbox_url = get_opt tbl "VPN_SINGBOX_URL";
          speed_tries = get_int tbl "VPN_SPEED_TRIES" 3;
          probe_workers = get_int tbl "VPN_PROBE_WORKERS" 8;
          probe_threshold =
            (match get_opt tbl "VPN_PROBE_THRESHOLD" with
             | Some v -> Option.value (int_of_string_opt v) ~default:100
             | None -> 100);
          speed_timeout_s =
            float_of_int (get_int tbl "VPN_SPEED_TIMEOUT" 5);
          speedtest_top = get_int tbl "VPN_SPEEDTEST_TOP" 5;
          speedtest_url =
            Option.value (get_opt tbl "VPN_SPEEDTEST_URL")
              ~default:
                "https://speed.cloudflare.com/__down?bytes=1000000";
          speedtest_timeout_s =
            float_of_int (get_int tbl "VPN_SPEEDTEST_TIMEOUT" 3);
        }

(* ---------- encoding helpers ---------- *)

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
        Buffer.add_char buf (Char.chr (hex_val s.[i + 1] * 16 + hex_val s.[i + 2]));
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
  let chars =
    List.init (String.length s) (String.get s)
    |> List.filter (fun c -> c <> ' ' && c <> '\n' && c <> '\r' && c <> '\t' && c <> '=')
  in
  if List.exists (fun c -> value c < 0) chars then None
  else
    let buf = Buffer.create (List.length chars * 3 / 4 + 3) in
    let rec go = function
      | a :: b :: c :: d :: rest ->
          let n =
            (value a lsl 18) lor (value b lsl 12) lor (value c lsl 6) lor value d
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

(* ---------- node parsing ---------- *)

let bogus_keywords =
  [
    "剩余流量";
    "到期";
    "官网";
    "套餐";
    "网址";
    "重置";
    "expire";
    "traffic";
    "telegram";
    "t.me/";
  ]

let is_bogus_label label =
  List.exists (fun kw -> contains_ci label kw) bogus_keywords

let is_direct_proxy_uri s =
  let l = String.lowercase_ascii s in
  starts_with l "http://" || starts_with l "https://"
  || starts_with l "socks5://" || starts_with l "socks5h://"

let scheme_of s =
  match String.index_opt s ':' with
  | Some i
    when i + 2 < String.length s && s.[i + 1] = '/' && s.[i + 2] = '/' ->
      Some (String.lowercase_ascii (String.sub s 0 i))
  | _ -> None

type parsed_url = {
  userinfo : string;
  host : string;
  port : int;
  query : (string * string) list;
  fragment : string;
}

let parse_uri_body rest =
  let rest, fragment =
    match String.index_opt rest '#' with
    | Some i ->
        ( String.sub rest 0 i,
          percent_decode (String.sub rest (i + 1) (String.length rest - i - 1)) )
    | None -> (rest, "")
  in
  let authority, query_s =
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
    if query_s = "" then []
    else
      String.split_on_char '&' query_s
      |> List.filter_map (fun pair ->
             match String.index_opt pair '=' with
             | Some i ->
                 Some
                   ( percent_decode (String.sub pair 0 i),
                     percent_decode
                       (String.sub pair (i + 1) (String.length pair - i - 1)) )
             | None -> Some (percent_decode pair, ""))
  in
  match String.rindex_opt authority '@' with
  | None -> None
  | Some at -> (
      let userinfo = percent_decode (String.sub authority 0 at) in
      let hostport = String.sub authority (at + 1) (String.length authority - at - 1) in
      let host, port_s =
        if starts_with hostport "[" then
          match String.index_opt hostport ']' with
          | Some close
            when close + 2 < String.length hostport && hostport.[close + 1] = ':' ->
              ( String.sub hostport 1 (close - 1),
                String.sub hostport (close + 2) (String.length hostport - close - 2) )
          | _ -> ("", "")
        else
          match String.rindex_opt hostport ':' with
          | Some i ->
              ( String.sub hostport 0 i,
                String.sub hostport (i + 1) (String.length hostport - i - 1) )
          | None -> (hostport, "")
      in
      match int_of_string_opt port_s with
      | Some port when host <> "" && port > 0 && port <= 65535 ->
          Some { userinfo; host; port; query; fragment }
      | _ -> None)

let qget q k =
  match List.assoc_opt k q with Some v when v <> "" -> Some v | _ -> None

let jstr k v = (k, Json.String v)
let jint k v = (k, Json.Number (string_of_int v))
let jbool k v = (k, Json.Bool v)

let tls_obj ?sni ?insecure ?fp ?(reality = None) enabled =
  if not enabled then []
  else
    let fields = [ jbool "enabled" true ] in
    let fields =
      match sni with Some s when s <> "" -> jstr "server_name" s :: fields | _ -> fields
    in
    let fields =
      match insecure with Some true -> jbool "insecure" true :: fields | _ -> fields
    in
    let fields =
      match fp with
      | Some f when f <> "" ->
          ("utls", Json.Object [ jbool "enabled" true; jstr "fingerprint" f ]) :: fields
      | _ -> fields
    in
    let fields =
      match reality with Some r -> ("reality", r) :: fields | None -> fields
    in
    [ ("tls", Json.Object (List.rev fields)) ]

let transport_of_query q =
  match qget q "type" with
  | Some "grpc" ->
      let svc =
        match qget q "serviceName" with
        | Some s when s <> "" -> s
        | _ ->
            (match qget q "path" with Some p when p <> "" -> p | _ -> "gun")
      in
      [
        ( "transport",
          Json.Object [ jstr "type" "grpc"; jstr "service_name" svc ] );
      ]
  | Some "httpupgrade" ->
      let path = Option.value (qget q "path") ~default:"/" in
      let fields = [ jstr "type" "httpupgrade"; jstr "path" path ] in
      let fields =
        match qget q "host" with
        | Some h -> fields @ [ jstr "host" h ]
        | None -> fields
      in
      [ ("transport", Json.Object fields) ]
  | Some "ws" ->
      let raw_path = Option.value (qget q "path") ~default:"/" in
      let path, ed =
        match String.index_opt raw_path '?' with
        | None -> (raw_path, None)
        | Some i ->
            let p = String.sub raw_path 0 i in
            let qs = String.sub raw_path (i + 1) (String.length raw_path - i - 1) in
            let ed =
              String.split_on_char '&' qs
              |> List.find_map (fun pair ->
                     match String.index_opt pair '=' with
                     | Some j when String.sub pair 0 j = "ed" ->
                         int_of_string_opt
                           (String.sub pair (j + 1) (String.length pair - j - 1))
                     | _ -> None)
            in
            ((if p = "" then "/" else p), ed)
      in
      let fields = [ jstr "type" "ws"; jstr "path" path ] in
      let fields =
        match qget q "host" with
        | Some h -> fields @ [ ("headers", Json.Object [ jstr "Host" h ]) ]
        | None -> fields
      in
      let fields =
        match ed with
        | Some n when n > 0 ->
            fields
            @ [
                jint "max_early_data" n;
                jstr "early_data_header_name" "Sec-WebSocket-Protocol";
              ]
        | _ -> fields
      in
      [ ("transport", Json.Object fields) ]
  | _ -> []

let outbound_of_uri ~tag uri =
  let uri = String.trim uri in
  match scheme_of uri with
  | None -> None
  | Some scheme -> (
      let rest = String.sub uri (String.length scheme + 3) (String.length uri - String.length scheme - 3) in
      match scheme with
      | "vless" -> (
          match parse_uri_body rest with
          | None -> None
          | Some u ->
              if is_bogus_label u.fragment then None
              else
                let security = Option.value (qget u.query "security") ~default:"none" in
                let sni =
                  match qget u.query "sni" with
                  | Some _ as s -> s
                  | None -> qget u.query "peer"
                in
                let reality =
                  if security = "reality" then
                    match qget u.query "pbk" with
                    | Some pbk ->
                        let rf = [ jbool "enabled" true; jstr "public_key" pbk ] in
                        let rf =
                          match qget u.query "sid" with
                          | Some sid -> rf @ [ jstr "short_id" sid ]
                          | None -> rf
                        in
                        Some (Json.Object rf)
                    | None -> None
                  else None
                in
                let tls_enabled = security = "tls" || security = "reality" in
                let base =
                  [
                    jstr "type" "vless";
                    jstr "tag" tag;
                    jstr "server" u.host;
                    jint "server_port" u.port;
                    jstr "uuid" u.userinfo;
                  ]
                in
                let base =
                  match qget u.query "flow" with
                  | Some flow -> base @ [ jstr "flow" flow ]
                  | None -> base
                in
                let fp = qget u.query "fp" in
                let base =
                  base
                  @ tls_obj ?sni ?fp ~reality tls_enabled
                  @ transport_of_query u.query
                in
                Some (Json.Object base))
      | "trojan" -> (
          match parse_uri_body rest with
          | None -> None
          | Some u ->
              if is_bogus_label u.fragment then None
              else
                let sni =
                  match qget u.query "sni" with
                  | Some _ as s -> s
                  | None -> qget u.query "peer"
                in
                let insecure =
                  match qget u.query "allowInsecure" with
                  | Some ("1" | "true") -> Some true
                  | _ -> None
                in
                Some
                  (Json.Object
                     ([
                        jstr "type" "trojan";
                        jstr "tag" tag;
                        jstr "server" u.host;
                        jint "server_port" u.port;
                        jstr "password" u.userinfo;
                      ]
                     @ tls_obj ?sni ?insecure true)))
      | "hysteria2" | "hy2" -> (
          match parse_uri_body rest with
          | None -> None
          | Some u ->
              if is_bogus_label u.fragment then None
              else
                let sni = qget u.query "sni" in
                let insecure =
                  match qget u.query "insecure" with
                  | Some ("1" | "true") -> Some true
                  | _ -> None
                in
                Some
                  (Json.Object
                     ([
                        jstr "type" "hysteria2";
                        jstr "tag" tag;
                        jstr "server" u.host;
                        jint "server_port" u.port;
                        jstr "password" u.userinfo;
                      ]
                     @ tls_obj ?sni ?insecure true)))
      | "ss" -> (
          (* Legacy form: ss://base64(method:password@host:port)#name
             has no '@' in the outer authority, so parse_uri_body
             fails; decode the whole rest first and re-parse. *)
          let legacy =
            match parse_uri_body rest with
            | Some _ -> None
            | None -> (
                match base64_decode rest with
                | None -> None
                | Some decoded -> parse_uri_body decoded)
          in
          match (match parse_uri_body rest with Some u -> Some u | None -> legacy) with
          | None -> None
          | Some u ->
              if is_bogus_label u.fragment then None
              else
                let cred =
                  match String.index_opt u.userinfo ':' with
                  | Some _ -> Some u.userinfo
                  | None -> base64_decode u.userinfo
                in
                match cred with
                | None -> None
                | Some c -> (
                    match String.index_opt c ':' with
                    | None -> None
                    | Some i ->
                        let method_ = String.sub c 0 i in
                        let password = String.sub c (i + 1) (String.length c - i - 1) in
                        Some
                          (Json.Object
                             [
                               jstr "type" "shadowsocks";
                               jstr "tag" tag;
                               jstr "server" u.host;
                               jint "server_port" u.port;
                               jstr "method" method_;
                               jstr "password" password;
                             ])))
      | "vmess" -> (
          match base64_decode rest with
          | None -> None
          | Some decoded -> (
              match Json.parse decoded with
              | Ok obj ->
                  let ps = Option.value (Json.find "ps" obj |> Option.map (function Json.String s -> s | _ -> "")) ~default:"" in
                  if is_bogus_label ps then None
                  else
                    let str_field k =
                      match Json.find k obj with
                      | Some (Json.String s) when s <> "" -> Some s
                      | _ -> None
                    in
                    let port =
                      match Json.find "port" obj with
                      | Some (Json.Number n) -> int_of_string_opt n
                      | Some (Json.String s) -> int_of_string_opt s
                      | _ -> None
                    in
                    (match (str_field "add", str_field "id", port) with
                     | Some host, Some uuid, Some port when port > 0 ->
                         let tls_enabled = str_field "tls" = Some "tls" in
                         let sni = str_field "sni" in
                         Some
                           (Json.Object
                              ([
                                 jstr "type" "vmess";
                                 jstr "tag" tag;
                                 jstr "server" host;
                                 jint "server_port" port;
                                 jstr "uuid" uuid;
                                 jstr "security" "auto";
                               ]
                              @ tls_obj ?sni tls_enabled))
                     | _ -> None)
              | Error _ -> None))
      | _ -> None)

(* ---------- subscription fetch & extraction ---------- *)

let run_cmd_capture = Breaklimit_common.run_cmd_capture

let fetch_url url =
  let code, body =
    run_cmd_capture [| "curl"; "-fsSL"; "--max-time"; "15"; url |]
  in
  if code = 0 && String.trim body <> "" then Some body else None

let extract_uris_from_text text =
  let trimmed = String.trim text in
  let candidates =
    let lines = String.split_on_char '\n' trimmed |> List.map String.trim in
    if List.exists (fun l -> scheme_of l <> None) lines then lines
    else
      match base64_decode trimmed with
      | Some decoded ->
          String.split_on_char '\n' decoded |> List.map String.trim
      | None -> lines
  in
  List.filter
    (fun l ->
      match scheme_of l with
      | Some ("vless" | "vmess" | "trojan" | "ss" | "hysteria2" | "hy2") -> true
      | _ -> false)
    candidates

let extract_json_outbounds text =
  match Json.parse text with
  | Ok obj -> (
      match Json.find "outbounds" obj with
      | Some (Json.Array items) ->
          List.filter_map
            (function
              | Json.Object fields as o -> (
                  match List.assoc_opt "type" fields with
                  | Some (Json.String ("direct" | "block" | "dns" | "selector" | "urltest")) ->
                      None
                  | Some (Json.String _) -> Some o
                  | _ -> None)
              | _ -> None)
            items
      | _ -> [])
  | Error _ -> []

(* Clash YAML proxy extractor. Handles both the inline form
     - {name: ..., type: ss, server: ..., port: ...}
   and the block form used by big subscriptions
     - name: ...
       type: vless
       server: ...
       port: 443
       ws-opts:
         path: /
         headers:
           Host: example.com
   Parsed into the same sing-box outbound objects the node links
   produce. Unknown fields are ignored; bogus info entries are dropped. *)
let extract_clash_uris text =
  let unquote v = strip_quotes (String.trim v) in
  let split_kv line =
    match String.index_opt line ':' with
    | Some i ->
        let k = String.trim (String.sub line 0 i) in
        let v = String.trim (String.sub line (i + 1) (String.length line - i - 1)) in
        Some (k, unquote v)
    | None -> None
  in
  let lines = String.split_on_char '\n' text in
  (* Group entries: each "- " line starts one, later indented lines
     belong to it until the next "- ". Nested maps are keyed by
     "parent.child" (ws-opts.headers.Host). *)
  let entries = ref [] in
  let current = ref [] in
  let stack = ref [] in
  let flush () =
    if !current <> [] then entries := List.rev !current :: !entries;
    current := []
  in
  List.iter
    (fun raw ->
      let line = String.trim raw in
      if line = "" || line.[0] = '#' then ()
      else if starts_with line "- " then begin
        flush ();
        stack := [];
        let rest = String.sub line 2 (String.length line - 2) |> String.trim in
        if contains_sub rest "{" then
          (* inline map on the same line *)
          let inner =
            String.sub rest (String.index rest '{' + 1)
              (String.rindex rest '}' - String.index rest '{' - 1)
          in
          String.split_on_char ',' inner
          |> List.iter (fun pair ->
                 match split_kv pair with
                 | Some (k, v) -> current := (k, v) :: !current
                 | None -> ())
        else (match split_kv rest with
              | Some (k, v) ->
                  current := (k, v) :: !current;
                  if v = "" then stack := [ (0, k) ]
              | None -> ())
      end
      else match split_kv line with
        | None -> ()
        | Some (k, v) ->
            let indent =
              let rec count i =
                if i < String.length raw && raw.[i] = ' ' then count (i + 1)
                else i
              in
              count 0
            in
            let rec pop () =
              match !stack with
              | (ind, _) :: rest when ind >= indent -> stack := rest; pop ()
              | _ -> ()
            in
            pop ();
            let prefix =
              match !stack with
              | [] -> ""
              | (_, parent) :: _ ->
                  let rec chain acc = function
                    | [] -> acc
                    | (_, name) :: rest -> chain (name ^ "." ^ acc) rest
                  in
                  chain parent (List.tl !stack) ^ parent ^ "."
            in
            let key = prefix ^ k in
            if v = "" then stack := (indent, k) :: !stack
            else current := (key, v) :: !current)
    lines;
  flush ();
  List.rev !entries
  |> List.filter_map (fun fields ->
         let get k = List.assoc_opt k fields in
         let name = Option.value (get "name") ~default:"" in
         if is_bogus_label name then None
         else
           match (get "type", get "server", Option.bind (get "port") int_of_string_opt) with
           | Some ("ss" | "shadowsocks"), Some server, Some port -> (
               match (get "cipher", get "password") with
               | Some cipher, Some pw ->
                   Some
                     (Json.Object
                        [
                          jstr "type" "shadowsocks";
                          jstr "tag" "clash";
                          jstr "server" server;
                          jint "server_port" port;
                          jstr "method" cipher;
                          jstr "password" pw;
                        ])
               | _ -> None)
           | Some "trojan", Some server, Some port ->
               Option.map
                 (fun pw ->
                   Json.Object
                     ([
                        jstr "type" "trojan";
                        jstr "tag" "clash";
                        jstr "server" server;
                        jint "server_port" port;
                        jstr "password" pw;
                      ]
                     @ tls_obj ?sni:(get "sni") true))
                 (get "password")
           | Some "vless", Some server, Some port ->
               Option.map
                 (fun uuid ->
                   let transport =
                     match get "network" with
                     | Some "ws" ->
                         let path = Option.value (get "ws-opts.path") ~default:"/" in
                         let host = get "ws-opts.headers.Host" in
                         [
                           ("transport",
                            Json.Object
                              ([ jstr "type" "ws"; jstr "path" path ]
                              @ match host with
                                | Some h ->
                                    [ ("headers", Json.Object [ jstr "Host" h ]) ]
                                | None -> []));
                         ]
                     | _ -> []
                   in
                   let tls =
                     Option.value (get "tls") ~default:"false" = "true"
                   in
                   Json.Object
                     ([
                        jstr "type" "vless";
                        jstr "tag" "clash";
                        jstr "server" server;
                        jint "server_port" port;
                        jstr "uuid" uuid;
                      ]
                     @ tls_obj ?sni:(get "servername") tls
                     @ transport))
                 (get "uuid")
           | Some "vmess", Some server, Some port ->
               Option.map
                 (fun uuid ->
                   Json.Object
                     ([
                        jstr "type" "vmess";
                        jstr "tag" "clash";
                        jstr "server" server;
                        jint "server_port" port;
                        jstr "uuid" uuid;
                        jstr "security" "auto";
                        jint "alter_id" 0;
                      ]
                     @ tls_obj ?sni:(get "servername")
                         (Option.value (get "tls") ~default:"false" = "true")))
                 (get "uuid")
           | Some "http", Some server, Some port ->
               (* Placeholder credentials ("null", "None", empty) mark
                  a broken entry: such a node never authenticates, so
                  it is excluded instead of cluttering the table. *)
               let placeholder v =
                 let v = String.lowercase_ascii (String.trim v) in
                 v = "" || v = "null" || v = "none" || v = "nil"
               in
               (match (get "username", get "password") with
                | Some u, Some pw when not (placeholder u) && not (placeholder pw) ->
                    Some
                      (Json.Object
                         ([
                            jstr "type" "http";
                            jstr "tag" "clash";
                            jstr "server" server;
                            jint "server_port" port;
                            jstr "username" u;
                            jstr "password" pw;
                          ]
                         @ tls_obj
                             (Option.value (get "tls") ~default:"false"
                              = "true")))
                | Some _, Some _ -> None
                | _ ->
                    Some
                      (Json.Object
                         ([
                            jstr "type" "http";
                            jstr "tag" "clash";
                            jstr "server" server;
                            jint "server_port" port;
                          ]
                         @ tls_obj
                             (Option.value (get "tls") ~default:"false"
                              = "true"))))
           | Some "hysteria2", Some server, Some port ->
               Option.map
                 (fun pw ->
                   Json.Object
                     ([
                        jstr "type" "hysteria2";
                        jstr "tag" "clash";
                        jstr "server" server;
                        jint "server_port" port;
                        jstr "password" pw;
                      ]
                     @ tls_obj ?sni:(get "sni") true))
                 (get "password")
           | _ -> None)
let log_line fmt =
  Printf.ksprintf (fun s -> prerr_endline ("[singbox-rotate] " ^ s)) fmt

(* ---------- sing-box binary discovery & optional install ---------- *)

(* Only reached when this plugin is installed and its
   proxy/resolve hook fires. This hook runs before the TUI exists,
   so it must never block or prompt: stdin/stdout are the plugin
   protocol and /dev/tty would corrupt the full-screen layout.
   Missing sing-box is only logged here; the interactive confirm
   lives in the tui part (/breaklimit-start asks via the host
   ui.dialog). VPN_AUTO_INSTALL_SINGBOX=1 installs silently. *)
let ensure_sing_box (cfg : cfg) : string option =
  match Breaklimit_common.find_sing_box () with
  | Some bin -> Some bin
  | None ->
      if cfg.auto_install then begin
        log_line "installing sing-box...";
        match Breaklimit_common.install_sing_box ?mirror:cfg.singbox_url () with
        | Some bin ->
            log_line "sing-box installed at %s" bin;
            Some bin
        | None ->
            log_line "sing-box install failed, plugin inactive";
            None
      end
      else begin
        log_line
          "sing-box not found; run /breaklimit-start in the TUI to install it, plugin inactive";
        None
      end

(* ---------- sing-box process & Clash API ---------- *)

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
          | _, _ :: _, _ -> Unix.getsockopt_error sock = None
          | _ -> false)
      | Unix.Unix_error _ -> false)

(* A random free loopback port (never the well-known proxy ports).
   Used when the configured Clash API port is taken by a foreign
   process, so sing-box can still start. *)
let free_port () =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () -> Unix.close sock)
    (fun () ->
      Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
      match Unix.getsockname sock with
      | Unix.ADDR_INET (_, port) -> port
      | _ -> 0)

(* Is the Clash API on [api_port] ours (it answers for the [pool]
   selector)? A foreign listener on the same port must not be
   reused, or every selector call silently targets it. *)
let clash_is_ours api_port =
  let url = Printf.sprintf "http://127.0.0.1:%d/proxies/pool" api_port in
  let code, _ =
    run_cmd_capture [| "curl"; "-fsS"; "--max-time"; "2"; url |]
  in
  code = 0

let start_sing_box bin config_path port api_port =
  Breaklimit_common.start_sing_box_process bin config_path port api_port

(* ---------- startup node probe ---------- *)

let clash_delay_once = Breaklimit_common.clash_delay_once

let min_opt a b =
  match (a, b) with
  | None, x -> x
  | x, None -> x
  | Some x, Some y -> Some (min x y)

(* Probe one node up to [tries] times; stop at the first success
   (best-of-tries only ever helped dead-flaky nodes, and re-probing
   a live node wastes the startup budget). *)
let probe_latency ~api_port ~tries ~timeout_ms tag =
  let rec loop left =
    if left <= 0 then None
    else
      match clash_delay_once ~api_port ~timeout_ms tag with
      | Some _ as ok -> ok
      | None -> loop (left - 1)
  in
  loop tries

(* Throughput sample: shared with the tui part
   (Breaklimit_common.measure_speed), so /breaklimit-status's
   测速 button and the startup probe agree. *)
let clash_put_pool ~api_port tag = Breaklimit_common.clash_put_pool ~api_port tag

let measure_speed = Breaklimit_common.measure_speed

(* Probe every node, drop dead ones, sort fastest-first and print
   the table to stderr. [meta] carries each tag's real identity
   (name/kind/port/transport/group); latency is filled in here and
   the speed sample runs for the fastest [speedtest_top] nodes.
   Returns the sorted node list ([] when nothing is usable). *)
let probe_and_sort_nodes cfg (meta : Breaklimit_common.node list) :
    Breaklimit_common.node list =
  let timeout_ms = int_of_float (cfg.speed_timeout_s *. 1000.) in
  (* Huge subscriptions: skip every network measurement and use the
     nodes as-is (VPN_PROBE_THRESHOLD, default 100; 0 disables).
     Region preference still applies (it is parsed from the name),
     but latency/speed stay 0 ("未测速") and no node is dropped. *)
  if cfg.probe_threshold > 0 && List.length meta > cfg.probe_threshold then begin
    log_line
      "%d node(s) > threshold %d: skipping probe and speed test, using them as-is"
      (List.length meta) cfg.probe_threshold;
    let rank (n : Breaklimit_common.node) =
      let rec index i = function
        | r :: _ when r <> "" && r = n.region -> i
        | _ :: rest -> index (i + 1) rest
        | [] -> List.length cfg.prefer_regions
      in
      index 0 cfg.prefer_regions
    in
    List.stable_sort
      (fun (a : Breaklimit_common.node) b -> compare (rank a) (rank b))
      (List.map (fun (n : Breaklimit_common.node) -> { n with ms = 0; speed = 0 }) meta)
  end
  else
  (* Every node stays in the table: a failed probe marks it
     alive = false instead of dropping it (the table is never
     cleared). *)
  let results =
    Breaklimit_common.pmap ~workers:cfg.probe_workers
      (fun (node : Breaklimit_common.node) ->
        match
          probe_latency ~api_port:cfg.api_port ~tries:cfg.speed_tries
            ~timeout_ms node.tag
        with
        | Some ms -> Some { node with ms; alive = true }
        | None ->
            log_line "probe %s (%s): dead (no response in %d tries)"
              node.name node.tag cfg.speed_tries;
            Some { node with alive = false })
      meta
  in
  (* Preferred regions first (in configured order), then usable
     nodes by latency; dead ones trail by name. *)
  let rank (n : Breaklimit_common.node) =
    match
      List.find_opt
        (fun region -> region <> "" && region = n.region)
        cfg.prefer_regions
    with
    | Some region ->
        let rec index i = function
          | r :: _ when r = region -> i
          | _ :: rest -> index (i + 1) rest
          | [] -> 0
        in
        index 0 cfg.prefer_regions
    | None -> List.length cfg.prefer_regions
  in
  (* Eligible-and-alive first (preferred region, then latency);
     excluded-region nodes are kept for display but never lead. *)
  let sorted =
    List.stable_sort
      (fun (a : Breaklimit_common.node) b ->
        match
          (a.eligible && a.alive, b.eligible && b.alive, a.alive, b.alive)
        with
        | true, true, _, _ ->
            let ra = rank a and rb = rank b in
            if ra <> rb then compare ra rb else compare a.ms b.ms
        | true, false, _, _ -> -1
        | false, true, _, _ -> 1
        | false, false, true, false -> -1
        | false, false, false, true -> 1
        | false, false, _, _ -> compare a.tag b.tag)
      results
  in
  (* Throughput only where it informs the order the user sees:
     the fastest few. The rest keep speed = 0 ("-"). *)
  let sorted =
    List.mapi
      (fun i (node : Breaklimit_common.node) ->
        if i < cfg.speedtest_top && node.eligible && node.alive then
          {
            node with
            speed =
              measure_speed ~port:cfg.port ~url:cfg.speedtest_url
                ~timeout_s:cfg.speedtest_timeout_s node.tag cfg.api_port;
          }
        else node)
      sorted
  in
  List.iteri
    (fun i (n : Breaklimit_common.node) ->
      log_line "%s" (Breaklimit_common.node_line ~current:"" i n))
    sorted;
  (match
     List.find_opt
       (fun (n : Breaklimit_common.node) -> n.eligible && n.alive)
       sorted
   with
   | None -> log_line "probe: no usable node, plugin inactive"
   | Some n ->
       log_line "probe: %d usable node(s), fastest %s %dms selected first"
         (List.length
            (List.filter
               (fun (x : Breaklimit_common.node) -> x.eligible && x.alive)
               sorted))
         n.name n.ms);
  sorted

(* ---------- runtime state ---------- *)

type runtime = {
  mutable cfg : cfg option;
  (* Tags in speed order, fastest first. [idx] is the position of
     the node currently selected in the pool selector. *)
  mutable tags : string list;
  (* Full probe table (tag, latency ms), fastest first; dead
     nodes are absent. Tags are stable within a run. *)
  mutable speed_ms : (string * int) list;
  (* Tags whose last probe answered; the switch chain skips the rest. *)
  mutable alive_tags : string list;
  mutable idx : int;
  mutable last_rotate : float;
  mutable pool_active : bool;
  (* Per-turn chain state: this turn's already-exhausted tags
     (answered free-limit on this egress) and the last attempt
     number seen, so a new attempt sequence resets the chain. *)
  mutable exhausted : string list;
  mutable chain_attempt : int;
}

let state =
  {
    cfg = None;
    tags = [];
    speed_ms = [];
    alive_tags = [];
    idx = 0;
    last_rotate = 0.0;
    pool_active = false;
    exhausted = [];
    chain_attempt = 0;
  }

let build_config ~port ~api_port ~tags ~eligible_tags ?default_tag outbounds =
  let tag_arr = Json.Array (List.map (fun t -> Json.String t) tags) in
  let urltest =
    Json.Object
      [
        jstr "type" "urltest";
        jstr "tag" "auto";
        ("outbounds", Json.Array (List.map (fun t -> Json.String t) eligible_tags));
        jstr "url" "https://www.gstatic.com/generate_204";
        jstr "interval" "5m";
      ]
  in
  (* The selector lists every node so manual picks keep working,
     but urltest (auto) only contains eligible ones, so an excluded
     region can never be auto-selected. *)
  let pool_tags =
    Json.Array (Json.String "auto" :: List.map (fun t -> Json.String t) tags)
  in
  let _ = tag_arr in
  let selector =
    let base =
      [
        jstr "type" "selector";
        jstr "tag" "pool";
        ("outbounds", pool_tags);
      ]
    in
    let base =
      match default_tag with
      | Some tag -> base @ [ jstr "default" tag ]
      | None -> base
    in
    Json.Object base
  in
  let direct = Json.Object [ jstr "type" "direct"; jstr "tag" "direct" ] in
  let inbound =
    Json.Object
      [
        jstr "type" "mixed";
        jstr "tag" "mixed-in";
        jstr "listen" "127.0.0.1";
        jint "listen_port" port;
      ]
  in
  let clash_api =
    Json.Object
      [
        jstr "external_controller" (Printf.sprintf "127.0.0.1:%d" api_port);
      ]
  in
  Json.Object
    [
      ("log", Json.Object [ jstr "level" "warn" ]);
      ("inbounds", Json.Array [ inbound ]);
      ("outbounds", Json.Array (selector :: urltest :: direct :: outbounds));
      ("route", Json.Object [ jstr "final" "pool" ]);
      ("experimental", Json.Object [ ("clash_api", clash_api) ]);
    ]

(* Region code of a node name: the flag emoji (two regional
   indicator code points, e.g. 🇭🇰 -> HK) when present, else a
   known country/region word, else "". Nodes with an excluded
   region are kept but marked unavailable. *)
let region_of_name name =
  let flag =
    let rec go i =
      if i + 7 >= String.length name then None
      else
        let hi = Char.code name.[i] in
        let lo = Char.code name.[i + 3] in
        if hi = 0xF0 && lo = 0xF0
           && Char.code name.[i + 1] = 0x9F
           && Char.code name.[i + 4] = 0x9F
           && Char.code name.[i + 2] >= 0x87
           && Char.code name.[i + 2] <= 0x86 + 26
           && Char.code name.[i + 5] >= 0x87
           && Char.code name.[i + 5] <= 0x86 + 26
        then
          Some
            (Printf.sprintf "%c%c"
               (Char.chr (Char.code 'A' + (Char.code name.[i + 2] - 0x87)))
               (Char.chr (Char.code 'A' + (Char.code name.[i + 5] - 0x87))))
        else go (i + 1)
    in
    go 0
  in
  match flag with
  | Some code -> code
  | None ->
      let words =
        [
          ("香港", "HK"); ("台湾", "TW"); ("美国", "US"); ("日本", "JP");
          ("新加坡", "SG"); ("韩国", "KR"); ("英国", "GB"); ("德国", "DE");
        ]
      in
      (match
         List.find_opt (fun (word, _) -> contains_ci name word) words
       with
       | Some (_, code) -> code
       | None -> "")

(* Human name of a node URI: the #fragment when present (percent
   decoded), else the host:port. Never echoes credentials. *)
let node_name_of_uri uri =
  let fragment =
    match String.index_opt uri '#' with
    | Some i -> String.sub uri (i + 1) (String.length uri - i - 1)
    | None -> ""
  in
  if fragment <> "" then
    (try percent_decode fragment with _ -> fragment)
  else
    match scheme_of uri with
    | Some scheme ->
        let rest =
          String.sub uri (String.length scheme + 3)
            (String.length uri - String.length scheme - 3)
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
        if hostport = "" then scheme else hostport
    | None -> uri

let string_field_of obj key =
  match Json.find key obj with Some (Json.String s) -> Some s | _ -> None

let int_field_of obj key =
  match Json.find key obj with
  | Some (Json.Number n) -> int_of_string_opt n
  | _ -> None

(* Metadata for the status table, read back from the generated
   outbound object (server address/type/port/transport are already
   there). *)
let node_meta_of_outbound ~tag ~name ~group ~exclude_regions
    (outbound : Json.t) =
  let kind =
    Option.value (string_field_of outbound "type") ~default:""
  in
  let host =
    Option.value (string_field_of outbound "server") ~default:""
  in
  let port =
    Option.value (int_field_of outbound "server_port") ~default:0
  in
  let transport =
    match Json.find "transport" outbound with
    | Some transport -> (
        match string_field_of transport "type" with
        | Some t -> t
        | None -> "tcp")
    | None -> "tcp"
  in
  {
    Breaklimit_common.tag = tag;
    name;
    host;
    kind;
    port;
    transport;
    group;
    region = region_of_name name;
    ms = 0;
    speed = 0;
    (* Probe reachability starts optimistic; the region policy is
       tracked separately in [eligible] so a successful probe can
       never resurrect an excluded node. *)
    alive = true;
    eligible = not (List.mem (region_of_name name) exclude_regions);
  }

let collect_outbounds ~sub_urls ~nodes ~sub_groups ~exclude_regions =
  let raw_nodes = ref [] in
  let direct_proxies = ref [] in
  (* (uri, group) so each node carries its subscription group. *)
  let add_uri group uri =
    if is_direct_proxy_uri uri then direct_proxies := uri :: !direct_proxies
    else raw_nodes := (uri, group) :: !raw_nodes
  in
  List.iter (add_uri "本地节点") nodes;
  let extra_objs = ref [] in
  List.iteri
    (fun index url ->
      let group =
        match List.nth_opt sub_groups index with
        | Some g -> g
        | None -> Printf.sprintf "订阅分组%d" (index + 1)
      in
      match fetch_url url with
      | None -> ()
      | Some body ->
          let uris = extract_uris_from_text body in
          if uris <> [] then List.iter (add_uri group) uris
          else begin
            let json_obs = extract_json_outbounds body in
            if json_obs <> [] then
              extra_objs :=
                !extra_objs @ List.map (fun o -> (o, group)) json_obs
            else
              extra_objs :=
                !extra_objs
                @ List.map (fun o -> (o, group)) (extract_clash_uris body)
          end)
    sub_urls;
  (* Dedup by node identity, not the raw link: the same server often
     appears under several names or in several subscriptions. *)
  let identity uri =
    match outbound_of_uri ~tag:"dedup" uri with
    | Some o ->
        let f name = Option.value (string_field_of o name) ~default:"" in
        let secret = if f "uuid" <> "" then f "uuid" else f "password" in
        Printf.sprintf "%s:%d:%s" (f "server")
          (Option.value (int_field_of o "server_port") ~default:0)
          secret
    | None -> uri
  in
  let seen = Hashtbl.create 32 in
  let uris =
    List.filter
      (fun (uri, _) ->
        let key = identity uri in
        if Hashtbl.mem seen key then false
        else begin
          Hashtbl.add seen key ();
          true
        end)
      (List.rev !raw_nodes)
  in
  let tagged = ref [] in
  let meta = ref [] in
  let counter = ref 0 in
  let next_tag () =
    incr counter;
    Printf.sprintf "node-%d" !counter
  in
  List.iter
    (fun (uri, group) ->
      let tag = next_tag () in
      match outbound_of_uri ~tag uri with
      | Some o ->
          tagged := (tag, o) :: !tagged;
          meta :=
            node_meta_of_outbound ~tag ~name:(node_name_of_uri uri) ~group
              ~exclude_regions o
            :: !meta
      | None -> ())
    uris;
  (* Same identity rule for outbound objects coming from Clash YAML /
     sing-box JSON subscriptions: one entry per server:port:secret. *)
  let extra_objs_dedup =
    let seen = Hashtbl.create 32 in
    List.filter
      (fun (obj, _) ->
        let f name =
          match Json.find name obj with
          | Some (Json.String v) -> v
          | Some (Json.Number n) -> n
          | _ -> ""
        in
        let secret = if f "uuid" <> "" then f "uuid" else f "password" in
        let key = Printf.sprintf "%s:%s:%s" (f "server") (f "server_port") secret in
        if Hashtbl.mem seen key then false
        else begin Hashtbl.add seen key (); true end)
      !extra_objs
  in
  List.iter
    (fun (obj, group) ->
      match obj with
      | Json.Object fields ->
          let tag = next_tag () in
          let fields =
            ("tag", Json.String tag)
            :: List.filter (fun (k, _) -> k <> "tag") fields
          in
          let outbound = Json.Object fields in
          tagged := (tag, outbound) :: !tagged;
          meta :=
            node_meta_of_outbound ~tag
              ~name:
                (Option.value (string_field_of outbound "server")
                   ~default:tag)
              ~group ~exclude_regions outbound
            :: !meta
      | _ -> ())
    extra_objs_dedup;
  (List.rev !direct_proxies, List.rev !tagged, List.rev !meta)

(* ---------- hooks ---------- *)

let outbound_of_direct_proxy ~tag uri =
  let uri = String.trim uri in
  match scheme_of uri with
  | Some (("http" | "https" | "socks5" | "socks5h") as scheme) ->
      let rest =
        String.sub uri (String.length scheme + 3)
          (String.length uri - String.length scheme - 3)
      in
      let rest =
        match String.index_opt rest '#' with
        | Some i -> String.sub rest 0 i
        | None -> rest
      in
      let rest =
        match String.index_opt rest '/' with
        | Some i -> String.sub rest 0 i
        | None -> rest
      in
      let userinfo, hostport =
        match String.rindex_opt rest '@' with
        | Some at ->
            ( Some (percent_decode (String.sub rest 0 at)),
              String.sub rest (at + 1) (String.length rest - at - 1) )
        | None -> (None, rest)
      in
      let host, port_s =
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
                String.sub hostport (i + 1) (String.length hostport - i - 1) )
          | None -> (hostport, "")
      in
      (match int_of_string_opt port_s with
       | Some port when host <> "" && port > 0 && port <= 65535 ->
           let sb_type =
             match scheme with
             | "socks5" | "socks5h" -> "socks"
             | _ -> "http"
           in
           let fields =
             [
               jstr "type" sb_type;
               jstr "tag" tag;
               jstr "server" host;
               jint "server_port" port;
             ]
           in
           let fields =
             match userinfo with
             | Some ui -> (
                 match String.index_opt ui ':' with
                 | Some c ->
                     fields
                     @ [
                         jstr "username" (String.sub ui 0 c);
                         jstr "password"
                           (String.sub ui (c + 1) (String.length ui - c - 1));
                       ]
                 | None -> fields)
             | None -> fields
           in
           let fields =
             if scheme = "https" then fields @ tls_obj true else fields
           in
           Some (Json.Object fields)
       | _ -> None)
  | _ -> None

let proxy_resolve_hook _event =
  match load_cfg () with
  | None -> Ok (Json.Object [])
  | Some cfg ->
      state.cfg <- Some cfg;
      if cfg.sub_urls = [] && cfg.nodes = [] then Ok (Json.Object [])
      else
        let direct_proxies, outbounds, meta =
          collect_outbounds ~sub_urls:cfg.sub_urls ~nodes:cfg.nodes
            ~sub_groups:cfg.sub_groups ~exclude_regions:cfg.exclude_regions
        in
        (* VPN_DEBUG_NODES=1: print the parsed node table (real
           subscription data, no probe, no state writes) and stop.
           Used to verify parsing on a machine without sing-box. *)
        if Sys.getenv_opt "VPN_DEBUG_NODES" = Some "1" then begin
          log_line "parsed %d node(s) from %d subscription(s)"
            (List.length meta) (List.length cfg.sub_urls);
          List.iteri
            (fun i (n : Breaklimit_common.node) ->
              log_line "%s" (Breaklimit_common.node_line ~current:"" i n))
            meta;
          Ok (Json.Object [])
        end
        else
        let direct_proxies = dedup_strings direct_proxies in
        let outbounds =
          if outbounds = [] && List.length direct_proxies = 1 then []
          else
            let counter = ref (List.length outbounds) in
            let extra =
              List.filter_map
                (fun uri ->
                  incr counter;
                  let tag = Printf.sprintf "node-%d" !counter in
                  Option.map (fun o -> (tag, o))
                    (outbound_of_direct_proxy ~tag uri))
                direct_proxies
            in
            outbounds @ extra
        in
        if outbounds = [] then
          match direct_proxies with
          | proxy :: _ -> Ok (Json.Object [ ("proxy", Json.String proxy) ])
          | [] -> Ok (Json.Object [])
        else
          (* Detection happens only here: this hook exists only
             when the breaklimit plugin is installed. *)
          let bin = ensure_sing_box cfg in
          (match bin with
           | None -> Ok (Json.Object [])
           | Some bin_path ->
               let tags = List.map fst outbounds in
               let obs = List.map snd outbounds in
               (* A foreign process on the Clash API port would make
                  sing-box exit at startup (bind: address already in
                  use) and every probe then fail. Keep our own
                  running instance, otherwise pick a free port. *)
               let api_port =
                 if port_listening cfg.api_port then
                   if clash_is_ours cfg.api_port then cfg.api_port
                   else begin
                     let port = free_port () in
                     log_line
                       "clash api port %d busy (not ours), using %d"
                       cfg.api_port port;
                     port
                   end
                 else cfg.api_port
               in
               (* Same for the mixed inbound: another instance already
                  bound to cfg.port would make this sing-box exit
                  ("listen tcp 127.0.0.1:PORT: bind: address already in
                  use") and the proxy env would never be set. Reuse the
                  port only when our own instance is answering on it. *)
               let port =
                 if port_listening cfg.port && api_port = cfg.api_port &&
                    clash_is_ours cfg.api_port
                 then cfg.port
                 else if port_listening cfg.port then begin
                   let port = free_port () in
                   log_line "mixed port %d busy (not ours), using %d"
                     cfg.port port;
                   port
                 end
                 else cfg.port
               in
               let cfg = { cfg with api_port; port } in
               state.cfg <- Some cfg;
               (* Eligible tags (region policy) feed urltest/auto so
                  excluded nodes are never auto-selected. Direct
                  proxies converted to outbounds above have no meta
                  entry yet; give them one so the probe table covers
                  every tag in the generated config. *)
               let meta_tags = List.map (fun (n : Breaklimit_common.node) -> n.tag) meta in
               let extra_meta =
                 List.filter_map
                   (fun tag ->
                     if List.mem tag meta_tags then None
                     else
                       Some
                         {
                           (Breaklimit_common.empty_node ~tag) with
                           Breaklimit_common.name = tag;
                           Breaklimit_common.group = "本地节点";
                         })
                   tags
               in
               let meta = meta @ extra_meta in
               let eligible_tags =
                 List.filter_map
                   (fun (n : Breaklimit_common.node) ->
                     if n.eligible then Some n.tag else None)
                   meta
               in
               let config_json =
                 build_config ~port:cfg.port ~api_port:cfg.api_port
                   ~tags ~eligible_tags obs
               in
               let config_path =
                 Filename.concat (state_dir ()) "sing-box.json"
               in
               let config_text = Json.to_string_pretty config_json ^ "\n" in
               let config_hash =
                 Breaklimit_common.sha256_hex_of_string config_text
               in
               let shared_before = Breaklimit_common.read_state () in
               (* Config changed since the running instance started:
                  kill only our own instance so the new outbounds
                  actually load instead of probing a stale config. *)
               if
                 shared_before.Breaklimit_common.config_hash <> ""
                 && shared_before.Breaklimit_common.config_hash <> config_hash
               then begin
                 log_line "sing-box config changed, restarting own instance";
                 ignore (Breaklimit_common.kill_own_sing_box ())
               end;
               if
                 write_file_0600 config_path config_text
                 && start_sing_box bin_path config_path cfg.port cfg.api_port
               then begin
                 log_line
                   "sing-box ready (%d node(s) loaded), probing..."
                   (List.length tags);
                 let probed = probe_and_sort_nodes cfg meta in
                 state.speed_ms <-
                   List.map
                     (fun (n : Breaklimit_common.node) -> (n.tag, n.ms))
                     probed;
                 state.alive_tags <-
                   List.filter_map
                     (fun (n : Breaklimit_common.node) ->
                       if n.alive then Some n.tag else None)
                     probed;
                 match
                   List.find_opt
                     (fun (n : Breaklimit_common.node) -> n.eligible && n.alive)
                     probed
                 with
                 | None ->
                     (* Nothing usable right now: stay inactive
                        and keep the previous node table (the
                        table is never cleared). *)
                     state.tags <- [];
                     state.pool_active <- false;
                     Ok (Json.Object [])
                 | Some fastest ->
                     (* Pin the selector only when the node was really
                        measured; with no probe (huge subscriptions)
                        the fastest entry is unverified, so keep the
                        selector on "auto" (urltest) and let sing-box
                        pick a live node itself. A pinned dead node
                        resets every connection. *)
                     if fastest.ms > 0 then ignore
                         (clash_put_pool ~api_port:cfg.api_port fastest.tag);
                     state.tags <- List.map (fun (n : Breaklimit_common.node) -> n.tag) probed;
                     state.idx <- 0;
                     state.exhausted <- [];
                     state.chain_attempt <- 0;
                     state.pool_active <- true;
                     (* Publish the probe table for the TUI part
                        (/breaklimit-status, /breaklimit-next). *)
                     ignore
                       (Breaklimit_common.update_state (fun shared ->
                            {
                              shared with
                              Breaklimit_common.nodes = probed;
                              current = fastest.tag;
                              current_ms = fastest.ms;
                              exhausted = [];
                              index = 1;
                              api_port = cfg.api_port;
                              port = cfg.port;
                              speed_tries = cfg.speed_tries;
                              speed_timeout_s =
                                int_of_float cfg.speed_timeout_s;
                              speedtest_top = cfg.speedtest_top;
                              speedtest_url = cfg.speedtest_url;
                              speedtest_timeout_s =
                                int_of_float cfg.speedtest_timeout_s;
                              config_hash;
                            }));
                     let proxy_url =
                       Printf.sprintf "socks5h://127.0.0.1:%d" cfg.port
                     in
                     log_line
                       "selected fastest node %s (%s, %dms), continuing"
                       fastest.name fastest.tag fastest.ms;
                     Ok (Json.Object [ ("proxy", Json.String proxy_url) ])
               end
               else Ok (Json.Object []))

let error_matches (cfg : cfg) event =
  match Json.find "error" event with
  | None -> false
  | Some err ->
      let status =
        match Json.find "status" err with
        | Some (Json.Number n) -> int_of_string_opt n
        | _ -> None
      in
      let status_hit =
        match status with
        | Some s -> List.mem s cfg.rotate_status
        | None -> false
      in
      (* No bare-status shortcut: 429 also covers transient gateway
         throttling and 404/403 can be unrelated routing errors, so
         a status alone only counts for non-429 codes the user
         explicitly configured. 429 always needs a body keyword. *)
      let status_hit =
        match status with
        | Some 429 -> false
        | _ -> status_hit
      in
      let body_parts =
        let str k obj =
          match Json.find k obj with Some (Json.String s) -> s | _ -> ""
        in
        let resp_body =
          match Json.find "response" err with
          | Some r -> str "body" r
          | None -> ""
        in
        [ str "type" err; str "message" err; resp_body ]
      in
      let haystack = String.concat "\n" body_parts in
      let kw_hit =
        cfg.rotate_keywords <> []
        && List.exists (fun kw -> contains_ci haystack kw) cfg.rotate_keywords
      in
      status_hit || kw_hit

let replace_field key value = function
  | Json.Object fields ->
      Json.Object ((key, value) :: List.filter (fun (k, _) -> k <> key) fields)
  | other -> other

let retry_hook event =
  (* The tui part (/breaklimit-next, /breaklimit-status 测速) writes the
     shared state; fold its current selection and spent list in before
     deciding, so a manual switch is not immediately undone here. *)
  let shared = Breaklimit_common.read_state () in
  (* Each host call is a fresh process here, so the in-memory pool_active
     flag is never set: the running pool (Clash API answers for the pool
     selector) is the real readiness signal, and the shared state file
     carries the node order written by proxy/resolve. *)
  if shared.Breaklimit_common.nodes = [] && state.tags = [] then Ok event
  else begin
  if state.tags = [] then
    state.tags <-
      List.map (fun (n : Breaklimit_common.node) -> n.tag) shared.nodes;
  (* Exhausted marks belong to one conversation: a new session starts
     with a clean chain, so a node spent in the previous one is not
     skipped while it may be perfectly usable. *)
  let session_id =
    match Json.find "sessionID" event with
    | Some (Json.String id) -> id
    | _ -> ""
  in
  let shared =
    if session_id <> "" && shared.Breaklimit_common.chain_session <> session_id
    then
      Breaklimit_common.update_state (fun s ->
          { s with
            Breaklimit_common.exhausted = [];
            chain_session = session_id;
          })
    else shared
  in
  (let rec index_of i = function
     | [] -> None
     | tag :: _ when tag = shared.current -> Some i
     | _ :: rest -> index_of (i + 1) rest
   in
   match index_of 0 state.tags with
   | Some index when shared.current <> "" ->
       state.idx <- index;
       state.exhausted <- shared.exhausted
   | _ -> ());
  if not shared.Breaklimit_common.enabled then
    (* /breaklimit-stop: the user disabled interception; let the
       free-limit error settle as it would without the plugin. *)
    Ok event
  else
    let cfg =
      match state.cfg with
      | Some _ as cfg -> cfg
      | None ->
          (* Fresh process: rebuild the runtime config from the
             saved sing-box config (ports) and the env defaults. *)
          (match load_cfg () with
           | Some cfg -> Some { cfg with port = shared.port; api_port = shared.api_port }
           | None -> None)
    in
    match cfg with
    | None -> Ok event
    | Some cfg ->
        let attempt =
          match Json.find "attempt" event with
          | Some (Json.Number n) -> Option.value (int_of_string_opt n) ~default:1
          | _ -> 1
        in
        (* A new attempt sequence (host restarted its schedule,
           e.g. a fresh turn) resets the exhausted set; within one
           sequence attempts only increase. *)
        if attempt < state.chain_attempt then begin
          state.exhausted <- [];
          state.chain_attempt <- attempt
        end
        else if attempt > state.chain_attempt then
          state.chain_attempt <- attempt;
        let current_tag =
          match List.nth_opt state.tags state.idx with
          | Some tag -> tag
          | None -> ""
        in
        let now = Unix.gettimeofday () in
        (* New process each call: last_rotate lives in shared state,
           not in memory (which would always be 0). *)
        let last_rotate_s = shared.Breaklimit_common.last_rotate_s in
        let node_of tag =
          List.find_opt
            (fun (n : Breaklimit_common.node) -> n.tag = tag)
            shared.Breaklimit_common.nodes
        in
        let usable tag =
          match node_of tag with
          | Some n -> n.eligible && n.alive
          | None -> false
        in
        let usable_count =
          List.length
            (List.filter
               (fun tag -> usable tag && not (List.mem tag state.exhausted))
               state.tags)
        in
        if
          attempt <= cfg.max_retry
          && usable_count > 0
          && now -. float_of_int last_rotate_s >= cfg.cooldown_s
          && error_matches cfg event
          (* Never replay a turn whose output the user has seen:
             the host settles partial output as failed and starts
             a fresh assistant, so a switch here would repeat
             visible content. The retry event carries no output
             flag; attempt 1 is always pre-output, and any later
             attempt in this chain is still pre-output because
             the chain only continues while freelimit arrives
             before any chunk. *)
        then begin
          (* The egress that just answered free-limit is spent
             for this turn (its quota window is exhausted). *)
          if current_tag <> "" then
            state.exhausted <- current_tag :: state.exhausted;
          (* Walk the speed-ordered list from the current
             position for the next node this turn has not spent. *)
          let n = List.length state.tags in
          (* Fresh process: alive_tags is empty, so fall back to the
             shared table (nodes marked unavailable are skipped). *)
          let alive tag =
            if state.alive_tags <> [] then
              List.mem tag state.alive_tags && usable tag
            else usable tag
          in
          (* Two passes: first skip cooling nodes (a recent failure on
             that egress), then accept them anyway if nothing else is
             left -- cooling is a hint, not a hard block, or a handful
             of failures would stall the chain entirely. Dead or spent
             nodes are always skipped. *)
          let rec next_from ~allow_cooling pos steps =
            if steps >= n then None
            else
              let cand = List.nth state.tags ((pos + steps) mod n) in
              if
                List.mem cand state.exhausted || not (alive cand)
                || ((not allow_cooling) && Breaklimit_common.cooling shared cand)
              then next_from ~allow_cooling pos (steps + 1)
              else Some ((pos + steps) mod n, cand)
          in
          match
            (match next_from ~allow_cooling:false state.idx 1 with
             | Some _ as found -> found
             | None -> next_from ~allow_cooling:true state.idx 1)
          with
          | None ->
              (* Chain exhausted: settle with the original
                 free-limit error (host shows its notice). *)
              log_line
                "free-limit chain exhausted after %d node(s), settling"
                (List.length state.exhausted);
              Ok event
          | Some (next_idx, next_tag) ->
              if clash_put_pool ~api_port:cfg.api_port next_tag then begin
                state.idx <- next_idx;
                state.last_rotate <- now;
                log_line
                  "free-limit on %s, switched to %s (attempt %d)"
                  current_tag next_tag attempt;
                (* Mirror into the shared state so the TUI's
                   /breaklimit-status shows the live selection. *)
                (* Persist both marks: the failed egress stays out of
                   the next chain even after a restart. *)
                let exhausted = state.exhausted in
                let next_ms =
                  match node_of next_tag with
                  | Some n -> n.ms
                  | None -> 0
                in
                ignore
                  (Breaklimit_common.update_state (fun s ->
                       let s =
                         Breaklimit_common.mark_cooling
                           (Breaklimit_common.prune_cooldown s)
                           current_tag
                       in
                       {
                         s with
                         Breaklimit_common.current = next_tag;
                         current_ms = next_ms;
                         exhausted;
                         index = next_idx + 1;
                         api_port = cfg.api_port;
                         port = cfg.port;
                         last_rotate_s = int_of_float now;
                       }));
                let decision =
                  Json.Object
                    [
                      ("retry", Json.Bool true);
                      ("delay", Json.Number "500");
                    ]
                in
                Ok (replace_field "decision" decision event)
              end
              else Ok event
        end
        else Ok event
  end

let () =
  serve_server
    {
      (default_server ~id:"singbox-rotate") with
      hooks =
        [
          {
            domain = "proxy";
            name = "resolve";
            provider_id = None;
            run = proxy_resolve_hook;
          };
          {
            domain = "session";
            name = "retry";
            provider_id = None;
            run = retry_hook;
          };
        ];
    }
