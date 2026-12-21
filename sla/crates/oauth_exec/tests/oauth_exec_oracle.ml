(* Differential oracle for the oauth_exec crate: drives the
   real lib/oauth_exec.ml over real lib/json.ml +
   lib/credential.ml + lib/provider_plugins.ml +
   lib/oauth_page.ml + lib/oauth_refresh.ml, with stub host
   faces byte-mirroring the SLA OeHost scripts:
   - env transport/now/sleep/getenv/save/storage/active/
     command_of/litellm_base scripted below;
   - Mcp_remote random_bytes scripted queue (sha256/base64url
     verbatim), Message.Identifier counter;
   - Auth_login types, Connect console section verbatim,
     Http_engine collected queue, Models_catalog
     provider_info type face for provider_plugins;
   - loopback listener and command spawn and openssl
     run_capture are REAL (fixed/ephemeral ports, /bin/sh
     commands, system openssl); the SLA side scripts the same
     callback requests / command steps / process outcomes.
   Printed values are normalized identically on both sides:
   ephemeral loopback ports -> PORT, DPoP proof -> header +
   claims + signature length, dpopKey coordinates -> lengths,
   callback page bodies -> length + sha256. *)

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      let b = Char.code c in
      if b >= 32 && b <= 126 && c <> '\\' then Buffer.add_char buf c
      else if c = '\\' then Buffer.add_string buf "\\\\"
      else Printf.bprintf buf "\\x%02x" b)
    s;
  Buffer.contents buf

let q s = "\"" ^ esc s ^ "\""
let oq = function None -> "~" | Some s -> q s
let out label value = Printf.printf "%s=%s\n%!" label value
let out_s label s = out label (q s)
let out_o label v = out label (oq v)
let out_i label n = out label (string_of_int n)
let out_b label b = out label (if b then "true" else "false")

(* Replace ephemeral/fixed loopback ports in printed URLs and
   bodies: 127.0.0.1:NNNN / localhost:NNNN and the
   form-encoded %3A forms. *)
let normalize_ports s =
  let replace_host host s =
    let needle = host ^ ":" in
    let ln = String.length needle and ls = String.length s in
    let buf = Buffer.create ls in
    let rec go i =
      if i >= ls then ()
      else if
        i + ln <= ls && String.sub s i ln = needle
        && i + ln < ls && s.[i + ln] >= '0' && s.[i + ln] <= '9'
      then begin
        Buffer.add_string buf needle;
        Buffer.add_string buf "PORT";
        let j = ref (i + ln) in
        while !j < ls && s.[!j] >= '0' && s.[!j] <= '9' do
          incr j
        done;
        go !j
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf
  in
  let replace_encoded host s =
    let needle = host ^ "%3A" in
    let ln = String.length needle and ls = String.length s in
    let buf = Buffer.create ls in
    let rec go i =
      if i >= ls then ()
      else if
        i + ln <= ls && String.sub s i ln = needle
        && i + ln < ls && s.[i + ln] >= '0' && s.[i + ln] <= '9'
      then begin
        Buffer.add_string buf needle;
        Buffer.add_string buf "PORT";
        let j = ref (i + ln) in
        while !j < ls && s.[!j] >= '0' && s.[!j] <= '9' do
          incr j
        done;
        go !j
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf
  in
  s |> replace_host "127.0.0.1" |> replace_host "localhost"
  |> replace_encoded "127.0.0.1" |> replace_encoded "localhost"

let sha256_hex s =
  let digest = Mcp_remote.sha256 s in
  let buf = Buffer.create 64 in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) digest;
  Buffer.contents buf

(* Json.t canonical form mirroring jsong_canon, with dpopKey
   coordinate normalization. *)
let rec canon = function
  | Json.Null -> "null"
  | Json.Bool b -> if b then "true" else "false"
  | Json.Number n -> "num:" ^ n
  | Json.String s -> "str:" ^ q s
  | Json.Array items ->
      "[" ^ String.concat "," (List.map canon items) ^ "]"
  | Json.Object fields ->
      "{"
      ^ String.concat ","
          (List.map
             (fun (k, v) ->
               esc k ^ ":"
               ^
               if k = "dpopKey" then canon_dpop_key v else canon v)
             fields)
      ^ "}"

and canon_dpop_key = function
  | Json.Object fields ->
      "{"
      ^ String.concat ","
          (List.map
             (fun (k, v) ->
               esc k ^ ":"
               ^
               match (k, v) with
               | ("x" | "y" | "d"), Json.String s ->
                   "str:" ^ q ("len:" ^ string_of_int (String.length s))
               | _ -> canon v)
             fields)
      ^ "}"
  | other -> canon other

let cred_str = function
  | Credential.Key { key; metadata } ->
      Printf.sprintf "key(key=%s,metadata=%s)" (q key)
        (match metadata with
         | None -> "~"
         | Some fields -> canon (Json.Object fields))
  | Credential.OAuth { method_id; refresh; access; expires; metadata } ->
      Printf.sprintf
        "oauth(method=%s,refresh=%s,access=%s,expires=%d,metadata=%s)"
        (q method_id) (q refresh) (q access) expires
        (match metadata with
         | None -> "~"
         | Some fields -> canon (Json.Object fields))
  | Credential.External { method_id; metadata } ->
      Printf.sprintf "external(method=%s,metadata=%s)" (q method_id)
        (match metadata with
         | None -> "~"
         | Some fields -> canon (Json.Object fields))

let pairs_str pairs =
  "["
  ^ String.concat ","
      (List.map (fun (k, v) -> "(" ^ q k ^ "," ^ q v ^ ")") pairs)
  ^ "]"

(* DPoP proof normalization: header/claims canon (jwk x/y as
   lengths) + raw signature byte length. *)
let normalize_dpop proof =
  match String.split_on_char '.' proof with
  | [ header; claims; signature ] ->
      let decode part =
        match
          Json.parse (Oauth_exec.base64url_decode part)
        with
        | Ok json -> json
        | Error _ -> Json.Null
      in
      let header_json =
        match decode header with
        | Json.Object fields ->
            Json.Object
              (List.map
                 (fun (k, v) ->
                   if k = "jwk" then (k, Json.String "jwk") else (k, v))
                 fields)
        | other -> other
      in
      let jwk_len =
        match decode header with
        | Json.Object fields -> (
            match List.assoc_opt "jwk" fields with
            | Some (Json.Object jwk) ->
                let len_of key =
                  match List.assoc_opt key jwk with
                  | Some (Json.String s) -> String.length s
                  | _ -> -1
                in
                Printf.sprintf "jwk(xlen=%d,ylen=%d)" (len_of "x")
                  (len_of "y")
            | _ -> "jwk(~)")
        | _ -> "jwk(~)"
      in
      Printf.sprintf "dpop(header=%s,%s,claims=%s,siglen=%d)"
        (canon header_json) jwk_len
        (canon (decode claims))
        (String.length (Oauth_exec.base64url_decode signature))
  | _ -> "dpop(malformed:" ^ q proof ^ ")"

let header_value_str (k, v) =
  if k = "DPoP" then normalize_dpop v else q (normalize_ports v)

let headers_str headers =
  "["
  ^ String.concat ","
      (List.map
         (fun ((k, _) as pair) -> "(" ^ q k ^ "," ^ header_value_str pair ^ ")")
         headers)
  ^ "]"

(* --- scripted env --- *)

type script = {
  http : (Oauth_exec.http_response, string) result list ref;
  http_log : Oauth_exec.http_request list ref;
  now : int ref;
  sleeps : int list ref;
  getenv_table : (string * string) list ref;
  save_queue : (unit, string) result list ref;
  save_log : (string * string option * Credential.value) list ref;
  storage : (string * Json.t) list ref;
  storage_log : (string * Json.t) list ref;
  active : (string * Credential.value option) list ref;
  command_of_table : (string * string * string list option) list ref;
  litellm_base : string option ref;
  respond_log : (int * string * string) list ref;
  on_http : (Oauth_exec.http_request -> unit) option ref;
}

let fresh_script () =
  Mcp_remote.reset ();
  Message.Identifier.reset ();
  Http_engine.reset ();
  {
    http = ref [];
    http_log = ref [];
    now = ref 1000000;
    sleeps = ref [];
    getenv_table = ref [];
    save_queue = ref [];
    save_log = ref [];
    storage = ref [];
    storage_log = ref [];
    active = ref [];
    command_of_table = ref [];
    litellm_base = ref None;
    respond_log = ref [];
    on_http = ref None;
  }

let queue_http script status headers body =
  script.http :=
    !(script.http)
    @ [ Ok { Oauth_exec.status; headers; body } ]

let queue_http_error script message =
  script.http := !(script.http) @ [ Error message ]

let make_env script : Oauth_exec.env =
  {
    transport =
      (fun request ->
        script.http_log := !(script.http_log) @ [ request ];
        (match !(script.on_http) with
         | Some hook -> hook request
         | None -> ());
        match !(script.http) with
        | item :: rest ->
            script.http := rest;
            item
        | [] -> Error "no scripted http response");
    user_agent = "opencode-test/1.0";
    now_ms = (fun () -> !(script.now));
    sleep_ms =
      (fun ms ->
        script.sleeps := !(script.sleeps) @ [ ms ];
        script.now := !(script.now) + ms);
    getenv = (fun name -> List.assoc_opt name !(script.getenv_table));
    save =
      (fun ~integration_id ~label value ->
        script.save_log :=
          !(script.save_log) @ [ (integration_id, label, value) ];
        match !(script.save_queue) with
        | item :: rest ->
            script.save_queue := rest;
            item
        | [] -> Ok ());
    storage_get = (fun key -> List.assoc_opt key !(script.storage));
    storage_set =
      (fun key value ->
        script.storage_log := !(script.storage_log) @ [ (key, value) ];
        script.storage :=
          (key, value)
          :: List.filter (fun (k, _) -> k <> key) !(script.storage));
    active_credential =
      (fun integration_id ->
        match List.assoc_opt integration_id !(script.active) with
        | Some value -> value
        | None -> None);
    command_of =
      (fun ~integration_id ~method_id ->
        List.find_map
          (fun (i, m, argv) ->
            if i = integration_id && m = method_id then Some argv
            else None)
          !(script.command_of_table)
        |> Option.join);
    litellm_base_url = !(script.litellm_base);
  }

let print_logs script =
  List.iteri
    (fun i (request : Oauth_exec.http_request) ->
      out
        (Printf.sprintf "http[%d]" i)
        (Printf.sprintf "%s %s headers=%s body=%s" request.meth
           (q (normalize_ports request.url))
           (headers_str request.headers)
           (q (normalize_ports request.body))))
    !(script.http_log);
  out "sleeps"
    ("["
    ^ String.concat "," (List.map string_of_int !(script.sleeps))
    ^ "]");
  List.iteri
    (fun i (integration_id, label, value) ->
      out
        (Printf.sprintf "save[%d]" i)
        (Printf.sprintf "(%s,%s,%s)" (q integration_id) (oq label)
           (cred_str value)))
    !(script.save_log);
  List.iteri
    (fun i (key, value) ->
      out
        (Printf.sprintf "storage_set[%d]" i)
        (Printf.sprintf "(%s,%s)" (q key) (canon value)))
    !(script.storage_log);
  List.iteri
    (fun i (status, content_type, body) ->
      out
        (Printf.sprintf "respond[%d]" i)
        (Printf.sprintf "(%d,%s,len=%d,sha256=%s)" status
           (q content_type) (String.length body) (sha256_hex body)))
    !(script.respond_log);
  List.iteri
    (fun i (entry : Http_engine.log_entry) ->
      out
        (Printf.sprintf "curl[%d]" i)
        (Printf.sprintf "%s %s headers=%s body=%s argv=[%s]" entry.meth
           (q (normalize_ports entry.url))
           (headers_str entry.headers)
           (q (normalize_ports entry.body))
           (String.concat "," (List.map q entry.argv))))
    !(Http_engine.log)

let auth_str (auth : Oauth_exec.authorization) =
  Printf.sprintf
    "auth(url=%s,instructions=%s,notice=%s,paste=%s,expires_at=%s)"
    (q (normalize_ports auth.url))
    (q auth.instructions) (oq auth.notice)
    (if auth.paste then "true" else "false")
    (match auth.expires_at with
     | None -> "~"
     | Some n -> string_of_int n)

let outcome_str = function
  | None -> "pending"
  | Some (Oauth_exec.Settled (label, value)) ->
      Printf.sprintf "settled(label=%s,cred=%s)" (oq label)
        (cred_str value)
  | Some (Oauth_exec.Failed message) -> "failed(" ^ q message ^ ")"

let print_auth_result label = function
  | Ok auth -> out label ("ok(" ^ auth_str auth ^ ")")
  | Error message -> out label ("error(" ^ q message ^ ")")

let print_cred_result label = function
  | Ok (label_value, value) ->
      out label
        (Printf.sprintf "ok(label=%s,cred=%s)" (oq label_value)
           (cred_str value))
  | Error message -> out label ("error(" ^ q message ^ ")")

let print_value_result label = function
  | Ok value -> out label ("ok(" ^ cred_str value ^ ")")
  | Error message -> out label ("error(" ^ q message ^ ")")

let print_unit_result label = function
  | Ok () -> out label "ok"
  | Error message -> out label ("error(" ^ q message ^ ")")

(* --- loopback client --- *)

let port_of_url url =
  let find needle =
    let ln = String.length needle and ls = String.length url in
    let rec go i =
      if i + ln > ls then None
      else if String.sub url i ln = needle then Some (i + ln)
      else go (i + 1)
    in
    go 0
  in
  let digits_from start =
    let j = ref start in
    while
      !j < String.length url && url.[!j] >= '0' && url.[!j] <= '9'
    do
      incr j
    done;
    int_of_string (String.sub url start (!j - start))
  in
  match find "127.0.0.1%3A" with
  | Some start -> digits_from start
  | None -> (
      match find "localhost%3A" with
      | Some start -> digits_from start
      | None -> (
          match find "127.0.0.1:" with
          | Some start -> digits_from start
          | None -> (
              match find "localhost:" with
              | Some start -> digits_from start
              | None -> failwith ("no port in url: " ^ url))))

let send_callback script port meth target body =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.connect sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
  let request =
    Printf.sprintf
      "%s %s HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: %d\r\n\r\n%s"
      meth target (String.length body) body
  in
  ignore
    (Unix.write sock (Bytes.of_string request) 0
       (String.length request));
  (script, sock)

let read_respond script sock =
  Unix.set_nonblock sock;
  let buf = Buffer.create 4096 in
  let chunk = Bytes.create 4096 in
  let deadline = Unix.gettimeofday () +. 2.0 in
  let rec loop () =
    match Unix.select [ sock ] [] [] 0.2 with
    | [], _, _ ->
        if Unix.gettimeofday () < deadline then loop ()
    | _ -> (
        match Unix.read sock chunk 0 (Bytes.length chunk) with
        | 0 -> ()
        | n ->
            Buffer.add_subbytes buf chunk 0 n;
            loop ()
        | exception _ -> ())
  in
  loop ();
  (try Unix.close sock with _ -> ());
  let raw = Buffer.contents buf in
  if raw = "" then
    script.respond_log :=
      !(script.respond_log) @ [ (0, "", "") ]
  else
    let header_end =
      let rec find i =
        if i + 3 < String.length raw
           && String.sub raw i 4 = "\r\n\r\n"
        then i
        else if i < String.length raw then find (i + 1)
        else String.length raw
      in
      find 0
    in
    let head = String.sub raw 0 header_end in
    let body =
      if header_end + 4 <= String.length raw then
        String.sub raw (header_end + 4)
          (String.length raw - header_end - 4)
      else ""
    in
    let lines = String.split_on_char '\n' head in
    let status =
      match lines with
      | first :: _ -> (
          match String.split_on_char ' ' (String.trim first) with
          | _ :: code :: _ ->
              Option.value (int_of_string_opt code) ~default:0
          | _ -> 0)
      | [] -> 0
    in
    let content_type =
      List.find_map
        (fun line ->
          let line = String.trim line in
          if
            String.length line > 13
            && String.lowercase_ascii (String.sub line 0 13)
               = "content-type:"
          then
            Some
              (String.trim
                 (String.sub line 13 (String.length line - 13)))
          else None)
        lines
      |> Option.value ~default:""
    in
    script.respond_log :=
      !(script.respond_log) @ [ (status, content_type, body) ]

let bytes_of_list list =
  String.of_seq (List.to_seq (List.map Char.chr list))

let range_bytes start count = List.init count (fun i -> start + i)

let oauth_cred method_id refresh access expires metadata =
  Credential.OAuth { method_id; refresh; access; expires; metadata }

let answer_of fields = Some fields

(* --- scenario helpers --- *)

let section name = out "section" name
let scenario name = out "scenario" name

let queue_random items =
  Mcp_remote.script := !(Mcp_remote.script) @ items

let set_now script now = script.now := now
let advance_now script delta = script.now := !(script.now) + delta

let param_of_url url key =
  Option.value (Oauth_exec.param (Oauth_exec.query_params url) key)
    ~default:""

let jwt_of_claims claims_json =
  Mcp_remote.base64url "{\"alg\":\"none\"}"
  ^ "." ^ Mcp_remote.base64url claims_json ^ ".sig"

let occupy_port port =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt sock Unix.SO_REUSEADDR true;
  Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
  Unix.listen sock 8;
  sock

let release_port sock = try Unix.close sock with _ -> ()

let print_poll label auth = out label (outcome_str (auth.Oauth_exec.poll ()))

let print_submit label auth text =
  match auth.Oauth_exec.submit with
  | None -> out label "no-submit"
  | Some submit -> print_unit_result label (submit text)

let callback_poll script auth sockets =
  let outcome = auth.Oauth_exec.poll () in
  List.iter (fun (_, sock) -> read_respond script sock) sockets;
  out "poll" (outcome_str outcome)

let meta fields = Some fields
let js value = Json.String value
let jn value = Json.Number (string_of_int value)
let jb value = Json.Bool value
let ja values = Json.Array (List.map (fun v -> Json.String v) values)

let print_refresh label result =
  match result with
  | None -> out label "none"
  | Some (Ok value) -> out label ("ok(" ^ cred_str value ^ ")")
  | Some (Error message) -> out label ("error(" ^ q message ^ ")")

let print_revoke label result =
  match result with
  | None -> out label "none"
  | Some (Ok ()) -> out label "ok"
  | Some (Error message) -> out label ("error(" ^ q message ^ ")")

let store_str store =
  "["
  ^ String.concat ","
      (List.map
         (fun (entry : Credential.entry) ->
           Printf.sprintf "entry(id=%s,integration=%s,label=%s,active=%s,cred=%s)"
             (q entry.id) (q entry.integration_id) (q entry.label)
             (if entry.active then "true" else "false")
             (cred_str entry.value))
         (Credential.all store))
  ^ "]"

let add_entry store id integration_id label active value =
  ignore
    (Credential.create store ~id ~label ~activate:active
       ~integration_id value)

let print_resolve label result =
  match result with
  | Ok None -> out label "ok(~)"
  | Ok (Some value) -> out label ("ok(" ^ cred_str value ^ ")")
  | Error error ->
      out label
        ("error(" ^ q (Oauth_refresh.error_message error) ^ ")")

let queue_curl exit_code raw =
  Http_engine.script :=
    !(Http_engine.script)
    @ [
        Ok
          {
            Http_engine.raw;
            stderr = "";
            status = Unix.WEXITED exit_code;
            timed_out = false;
            too_large = false;
            engine = "curl";
          };
      ]

let queue_curl_error () =
  Http_engine.script :=
    !(Http_engine.script) @ [ Error "no scripted curl response" ]

let print_curl label result =
  match result with
  | Ok (response : Oauth_exec.http_response) ->
      out label
        (Printf.sprintf "ok(status=%d,headers=%s,body=%s)"
           response.status (headers_str response.headers)
           (q response.body))
  | Error message -> out label ("error(" ^ q message ^ ")")

(* Fixed test vectors (generated once for this differential;
   RSA/EC keys are throwaway test keys). *)
let rsa_n =
  "mjOZzMcvECBuDVzzhpjX20nOS4wHyP6jcC0OX2OD9109neugOlQpXEX3Uvgv5WM-JECvM1knSvMgx3C5L4sTPd68GybPqk725hpNnnCKGV5wi-H3i8MEps7DUYW9MLnug_k89HXQeIlhFtrOZV89JQzfqKSYnk64YKgkccIedUe9Y_hojZ1ppRCK0UkbdGrCNNauzGlFqqRPGCqpURrcxQwwOhgH5YdHEW1waRlDIq08ONaI2O-hJi936ihoaIQBdE0uFDvDMCSG8q-z8N9_IvmT41hq6krvucWcjiGcAScHgdtd2cDwDiCvl735lvFsZoP-xiVFBxP51VGXKoMPnQ"

let rsa_e = "AQAB"

let jwks_json =
  Printf.sprintf
    "{\"keys\":[{\"kty\":\"RSA\",\"use\":\"sig\",\"alg\":\"RS256\",\"kid\":\"test-key-1\",\"n\":\"%s\",\"e\":\"%s\"}]}"
    rsa_n rsa_e

let chatgpt_token =
  "eyJhbGciOiJSUzI1NiIsImtpZCI6InRlc3Qta2V5LTEiLCJ0eXAiOiJKV1QifQ.eyJpc3MiOiJodHRwczovL2F1dGgub3BlbmFpLmNvbSIsImF1ZCI6ImNsaWVudC1hYmMiLCJleHAiOjIwMDAwMDAwMDAsIm5iZiI6MTAwMCwic3ViIjoidXNlci0xMjMiLCJub25jZSI6ImJtOXVZMlUiLCJlbWFpbCI6InVzZXJAZXhhbXBsZS5jb20ifQ.Mje0f3Qho2UH9TucPm5kofZrgJVzbs8rXPaPagd1FoaQYmHTVx2y_5AbcCYmd0xn-rk856dFcRoRyBzqR4Bo_sdAC19GuOidjugWztFr4b7ZziUnr0uak6_pkHYo7kYhqpUCnjS-TSmAxWYALu8LQb_CbpBSHl-HcH-g8agFjlDbR7WIe3TstpXCmItflpGpzr98S_z1gTgPL2vsiAVHk0ExlKAMdSkH4yxNh2dVFo59MjDUlLmkhzJK4p1DMJjq04K4RS3oEY8L_Vr5Gd3SWYb4JbhlsfKz1Vy2jQPCdQ-7Phq5V3LOpt_wjHBafAQ3pGMM5Lk7-sV91CppzsK-qA"

let chatgpt_token_bad_aud =
  "eyJhbGciOiJSUzI1NiIsImtpZCI6InRlc3Qta2V5LTEiLCJ0eXAiOiJKV1QifQ.eyJpc3MiOiJodHRwczovL2F1dGgub3BlbmFpLmNvbSIsImF1ZCI6Im90aGVyLWNsaWVudCIsImV4cCI6MjAwMDAwMDAwMCwibmJmIjoxMDAwLCJzdWIiOiJ1c2VyLTEyMyIsIm5vbmNlIjoiYm05dVkyVSIsImVtYWlsIjoidXNlckBleGFtcGxlLmNvbSJ9.ZV8Aji-5cVa_1e4-48gwHebeTJEiV-ukbD0-ojz1-92DunQMkGD94pP1JSz4OGLMDJWzdsOBxkRQ7Hw0Vkdci0Ni2mp4RKpusDzryofK6pQlWZM9ZY2P4hD5zzBzkh5TdN_VoShW-GhuPbusAZ68CQ2-1X3cd0dKslClKbvATz78il7QlcFT6ooYpcFMvL-9hTjEFsz7cNdRGDcjeobFPUPIjiFz27yl2bBFuTrfUjGUu0IkMfAgCyFzYwEXi-x3Rh-w53VIomlOsrgLzb7MBJBhYGF5qDs_30r8ripSY_ZovxfuUokr0tBVSVlmTdiEfQXLLrrHiNnl98hUh59dg"

let ec_x = "wm4ciiUTjtdZgnBTR73UCf6QWggcO2nhUtT9SnzuY2o"
let ec_y = "-BBpS0jou1bP4g0EYrttCYBeSEu6wY193ka6TfFF2u0"
let ec_d = "z0eWLGq3AOWZaJI1YU180CIu2DE6CiigxK6TTKOUNs4"

let dpop_metadata =
  meta
    [
      ( "dpopKey",
        Json.Object
          [
            ("kty", js "EC");
            ("crv", js "P-256");
            ("x", js ec_x);
            ("y", js ec_y);
            ("d", js ec_d);
          ] );
    ]

let hex_of s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf

let section_unit () =
  section "unit";
  scenario "helpers";
  out_s "trim" (Oauth_exec.trim "  hello\t\n");
  out_b "starts" (Oauth_exec.starts_with ~prefix:"ab" "abc");
  out_b "starts_false" (Oauth_exec.starts_with ~prefix:"abd" "abc");
  out_b "ends" (Oauth_exec.ends_with ~suffix:"bc" "abc");
  out_s "strip_slashes" (Oauth_exec.strip_trailing_slashes "https://x///");
  out_b "contains" (Oauth_exec.contains ~needle:"ell" "hello");
  out_b "contains_empty" (Oauth_exec.contains ~needle:"" "hello");
  out_s "url_encode" (Oauth_exec.url_encode "a b+c/d~e*f");
  out_s "url_decode" (Oauth_exec.url_decode "a+b%2Bc%zz%2");
  out_s "form_encode"
    (Oauth_exec.form_encode [ ("a b", "c+d"); ("x", "y/z") ]);
  out "query_params"
    (pairs_str
       (Oauth_exec.query_params
          "https://x/cb?a=1&b=two+words&c#frag=9"));
  out "query_fragment"
    (pairs_str (Oauth_exec.query_params "https://x/cb#access_token=t&state=s"));
  out_o "origin" (Oauth_exec.origin_of "https://x.example:8443/a/b");
  out_o "origin_bad" (Oauth_exec.origin_of "ftp://x.example/a");
  out_o "host" (Oauth_exec.host_of "http://127.0.0.1:8080/callback");
  out_s "b64_decode" (Oauth_exec.base64url_decode "aGVsbG8td29ybGQ");
  out_s "b64_encode" (Oauth_exec.base64_encode "hello?");
  out "jwt_claims"
    (match
       Oauth_exec.jwt_claims
         (jwt_of_claims "{\"sub\":\"u1\",\"exp\":123}")
     with
     | Some json -> canon json
     | None -> "~");
  out "jwt_bad"
    (match Oauth_exec.jwt_claims "not-a-jwt" with
     | Some json -> canon json
     | None -> "~");
  scenario "pasted";
  let print_pasted label text =
    match Oauth_exec.pasted ~state:"st1" text with
    | Ok (`Code (params, code)) ->
        out label
          (Printf.sprintf "code(%s,%s)" (q code) (pairs_str params))
    | Ok (`Provider_error (params, error)) ->
        out label
          (Printf.sprintf "provider_error(%s,%s)" (q error)
             (pairs_str params))
    | Error message -> out label ("error(" ^ q message ^ ")")
  in
  print_pasted "pasted_code" "http://127.0.0.1:9/cb?code=abc&state=st1#code=no";
  print_pasted "pasted_error"
    "http://127.0.0.1:9/cb?error=access_denied&error_description=Nope&state=st1";
  print_pasted "pasted_wrong_state" "http://127.0.0.1:9/cb?code=abc&state=other";
  print_pasted "pasted_no_scheme" "code=abc&state=st1";
  print_pasted "pasted_no_code" "http://127.0.0.1:9/cb?state=st1";
  scenario "provider_faces";
  out_s "snowflake_norm1"
    (Oauth_exec.snowflake_normalize_account
       " https://ACME.snowflakecomputing.com/ ");
  out_s "snowflake_norm2"
    (Oauth_exec.snowflake_normalize_account "acme.eu-west");
  out_s "gitlab_describe_bundled"
    (Oauth_exec.gitlab_describe_client
       Provider_plugins.Gitlab.bundled_client_id);
  out_s "gitlab_describe_custom"
    (Oauth_exec.gitlab_describe_client "custom-client-123456");
  out_s "gitlab_grant_failure"
    (Oauth_exec.gitlab_grant_failure "invalid_grant: bad code"
       "custom-client-123456");
  let poe_params =
    [ ("state", "st"); ("iss", "https://evil.example"); ("code", "c") ]
  in
  out_o "poe_callback_issuer"
    (Provider_plugins.Poe.callback_error ~state:"st"
       ~param:(Oauth_exec.param poe_params));
  out_o "poe_callback_state_echo"
    (Provider_plugins.Poe.callback_error ~state:"secretstate"
       ~param:
         (Oauth_exec.param
            [
              ("state", "secretstate");
              ("error", "denied");
              ("error_description", "bad SECRETSTATE here");
            ]));
  out_b "poe_cancelled"
    (Provider_plugins.Poe.cancelled ~state:"st"
       ~param:
         (Oauth_exec.param
            [ ("state", "st"); ("error", "access_denied") ]));
  out "poe_expires_none"
    (match Provider_plugins.Poe.expires ~now_ms:1000 None with
     | Ok value -> string_of_int value
     | Error message -> "error(" ^ q message ^ ")");
  out "poe_expires_value"
    (match Provider_plugins.Poe.expires ~now_ms:1000 (Some 60) with
     | Ok value -> string_of_int value
     | Error message -> "error(" ^ q message ^ ")");
  out "poe_expires_huge"
    (match
       Provider_plugins.Poe.expires ~now_ms:1000
         (Some 8640000000001)
     with
     | Ok value -> string_of_int value
     | Error message -> "error(" ^ q message ^ ")");
  out_o "gateway_v1"
    (Provider_plugins.gateway_url " https://lite.example.com/v1/ " "/v1");
  out_o "gateway_query"
    (Provider_plugins.gateway_url "https://lite.example.com/proxy?x=1" "/v1");
  out_o "gateway_bad" (Provider_plugins.gateway_url "lite.example.com" "/v1");
  out_s "copilot_domain"
    (Provider_plugins.Copilot.normalize_domain "https://ghe.example.com/");
  out_o "copilot_entitlement_signup"
    (Provider_plugins.Copilot.entitlement_error ~chat_enabled:false
       ~can_signup_for_limited:true);
  out_o "copilot_entitlement_none"
    (Provider_plugins.Copilot.entitlement_error ~chat_enabled:true
       ~can_signup_for_limited:false);
  scenario "console_faces";
  (match Connect.normalize_server "https://console.example.com/path///" with
   | Ok value -> out_s "console_normalize" value
   | Error message -> out_s "console_normalize" message);
  (match Connect.normalize_server "ftp://console.example.com" with
   | Ok value -> out_s "console_normalize_bad" value
   | Error message -> out_s "console_normalize_bad" message);
  out_s "console_server_legacy"
    (Connect.console_server
       [ ("server", js "https://console.opencode.ai/team") ]);
  out_s "console_server_default" (Connect.console_server []);
  (match
     Connect.console_verification_url
       ~server:"https://opencode.ai/console" "device?code=1"
   with
   | Ok value -> out_s "console_verify_relative" value
   | Error message -> out_s "console_verify_relative" message);
  (match
     Connect.console_verification_url
       ~server:"https://opencode.ai/console" "ftp://evil.example/x"
   with
   | Ok value -> out_s "console_verify_bad" value
   | Error message -> out_s "console_verify_bad" message);
  let orgs = [ ("org-b", "Beta"); ("org-a", "Alpha"); ("org-c", "Alpha") ] in
  (match Connect.console_choose_org ~org_id:None orgs with
   | Ok (Some (id, name)) -> out "choose_org_sorted" (pairs_str [ (id, name) ])
   | Ok None -> out "choose_org_sorted" "~"
   | Error message -> out "choose_org_sorted" ("error(" ^ q message ^ ")"));
  (match Connect.console_choose_org ~org_id:(Some "missing") orgs with
   | Ok (Some (id, name)) -> out "choose_org_missing" (pairs_str [ (id, name) ])
   | Ok None -> out "choose_org_missing" "~"
   | Error message -> out "choose_org_missing" ("error(" ^ q message ^ ")"));
  (match Connect.console_choose_org ~org_id:None [] with
   | Ok (Some (id, name)) -> out "choose_org_personal" (pairs_str [ (id, name) ])
   | Ok None -> out "choose_org_personal" "~"
   | Error message -> out "choose_org_personal" ("error(" ^ q message ^ ")"));
  out "device_step_pending"
    (match Connect.device_poll_step (`Error "authorization_pending") with
     | Connect.Device_pending -> "pending"
     | Connect.Device_slow_down -> "slow_down"
     | Connect.Device_failed message -> "failed(" ^ q message ^ ")"
     | Connect.Device_token -> "token");
  out "device_step_failed"
    (match Connect.device_poll_step (`Error "access_denied") with
     | Connect.Device_pending -> "pending"
     | Connect.Device_slow_down -> "slow_down"
     | Connect.Device_failed message -> "failed(" ^ q message ^ ")"
     | Connect.Device_token -> "token");
  scenario "supported";
  List.iter
    (fun (integration, method_id) ->
      out
        ("supported." ^ integration ^ "." ^ method_id)
        (if
           Oauth_exec.supported ~integration_id:integration
             ~method_id
         then "true"
         else "false"))
    [
      ("github-copilot", "device");
      ("xai", "browser");
      ("gitlab", "pkce");
      ("openai", "chatgpt-token-sharing");
      ("openai", "chatgpt-browser");
      ("openai", "chatgpt-headless");
      ("google-ai-plan", "google");
      ("poe", "browser");
      ("snowflake-cortex", "browser");
      ("litellm", "browser");
      ("digitalocean", "browser");
      ("opencode", "device");
      ("openai", "device");
      ("unknown", "browser");
    ];
  scenario "dpop_units";
  out_s "der_length_127" (hex_of (Oauth_exec.der_length 127));
  out_s "der_length_128" (hex_of (Oauth_exec.der_length 128));
  out_s "der_length_300" (hex_of (Oauth_exec.der_length 300));
  out_s "der_tlv" (hex_of (Oauth_exec.der_tlv 0x04 "abc"));
  out_s "pad32_short" (hex_of (Oauth_exec.pad32 "\x01\x02"));
  out_s "pad32_long"
    (hex_of (Oauth_exec.pad32 (bytes_of_list (range_bytes 1 40))));
  let key : Oauth_exec.dpop_key = { x = ec_x; y = ec_y; d = ec_d } in
  out_s "ec_private_der" (hex_of (Oauth_exec.ec_private_der key));
  out_s "ec_pem"
    (Oauth_exec.pem_of_der "EC PRIVATE KEY"
       (Oauth_exec.ec_private_der key));
  out "dpop_key_json" (canon (Oauth_exec.dpop_key_to_json key));
  out "dpop_key_of_json"
    (match
       Oauth_exec.dpop_key_of_json (Oauth_exec.dpop_key_to_json key)
     with
     | Some parsed ->
         Printf.sprintf "key(xlen=%d,ylen=%d,dlen=%d)"
           (String.length parsed.x) (String.length parsed.y)
           (String.length parsed.d)
     | None -> "~");
  let der_sig =
    bytes_of_list
      ([ 0x30; 0x44; 0x02; 0x20 ] @ range_bytes 1 32
       @ [ 0x02; 0x20 ] @ range_bytes 33 32)
  in
  out_o "der_to_raw"
    (Option.map hex_of (Oauth_exec.der_to_raw_signature der_sig));
  out_o "der_to_raw_bad"
    (Option.map hex_of (Oauth_exec.der_to_raw_signature "junk"));
  out_s "rsa_pem"
    (Oauth_exec.rsa_public_pem
       ~n:(Oauth_exec.base64url_decode rsa_n)
       ~e:(Oauth_exec.base64url_decode rsa_e));
  (match Oauth_exec.dpop_generate () with
   | Ok generated ->
       out "dpop_generate"
         (Printf.sprintf "key(xlen=%d,ylen=%d,dlen=%d)"
            (String.length generated.x) (String.length generated.y)
            (String.length generated.d))
   | Error message -> out "dpop_generate" ("error(" ^ q message ^ ")"));
  (match
     Oauth_exec.dpop_proof ~key
       ~url:"https://oauth2.googleapis.com/token?x=1" ~jti:"jti-1"
       ~iat:1000 ~nonce:(Some "nonce-1")
   with
   | Ok proof -> out "dpop_proof" (normalize_dpop proof)
   | Error message -> out "dpop_proof" ("error(" ^ q message ^ ")"));
  scenario "verify_rs256";
  let jwks =
    match Json.parse jwks_json with Ok json -> json | Error _ -> Json.Null
  in
  print_unit_result "verify_valid"
    (Oauth_exec.verify_rs256 ~jwks ~token:chatgpt_token);
  let bad_sig_token =
    let parts = String.split_on_char '.' chatgpt_token in
    match parts with
    | [ h; p; _ ] -> h ^ "." ^ p ^ "." ^ Mcp_remote.base64url "bad"
    | _ -> chatgpt_token
  in
  print_unit_result "verify_bad_sig"
    (Oauth_exec.verify_rs256 ~jwks ~token:bad_sig_token);
  print_unit_result "verify_bad_alg"
    (Oauth_exec.verify_rs256 ~jwks
       ~token:(jwt_of_claims "{\"sub\":\"u\"}"));
  let jwks_wrong_kid =
    match
      Json.parse
        (Printf.sprintf
           "{\"keys\":[{\"kty\":\"RSA\",\"kid\":\"other\",\"n\":\"%s\",\"e\":\"%s\"}]}"
           rsa_n rsa_e)
    with
    | Ok json -> json
    | Error _ -> Json.Null
  in
  print_unit_result "verify_unknown_kid"
    (Oauth_exec.verify_rs256 ~jwks:jwks_wrong_kid ~token:chatgpt_token);
  print_unit_result "verify_malformed"
    (Oauth_exec.verify_rs256 ~jwks ~token:"only.two")


let section_device () =
  section "device";
  scenario "copilot_enterprise_missing";
  let script = fresh_script () in
  let env = make_env script in
  print_auth_result "auth"
    (Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device"
       ~answer:(answer_of [ ("deploymentType", js "enterprise") ]));
  print_logs script;
  scenario "copilot_device_failures";
  let script = fresh_script () in
  queue_http script 500 [] "boom";
  let env = make_env script in
  print_auth_result "auth_status"
    (Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None);
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 [] "{\"verification_uri\":\"https://x\"}";
  let env = make_env script in
  print_auth_result "auth_invalid"
    (Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None);
  print_logs script;
  let script = fresh_script () in
  queue_http_error script "network down";
  let env = make_env script in
  print_auth_result "auth_transport"
    (Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None);
  print_logs script;
  scenario "copilot_pending_slow_success_enterprise";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://ghe.example.com/login/device\",\"user_code\":\"ABCD-1234\",\"device_code\":\"dev-code-1\",\"interval\":5}";
  queue_http script 200 [] "{\"error\":\"authorization_pending\"}";
  queue_http script 200 [] "{\"error\":\"slow_down\",\"interval\":7}";
  queue_http script 200 [] "{\"access_token\":\"copilot-access\"}";
  queue_http script 200 []
    "{\"chat_enabled\":true,\"endpoints\":{\"api\":\"https://api.ghe.example.com///\"}}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device"
       ~answer:
         (answer_of
            [
              ("deploymentType", js "enterprise");
              ("enterpriseUrl", js "https://ghe.example.com/");
            ])
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll_pending" auth;
       print_poll "poll_slow" auth;
       print_poll "poll_success" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "copilot_entitlement_denied";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"WXYZ\",\"device_code\":\"dev2\",\"interval\":1}";
  queue_http script 200 [] "{\"access_token\":\"tok2\"}";
  queue_http script 200 []
    "{\"chat_enabled\":false,\"can_signup_for_limited\":true}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "copilot_user_failure_success";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"WXYZ\",\"device_code\":\"dev3\"}";
  queue_http script 200 [] "{\"error\":\"expired_token\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll_expired" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"WXYZ\",\"device_code\":\"dev4\",\"interval\":2}";
  queue_http script 200 [] "{\"access_token\":\"tok4\"}";
  queue_http_error script "user endpoint down";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None
   with
   | Ok auth -> print_poll "poll_user_down" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "xai_authorize_failures";
  let script = fresh_script () in
  queue_http script 400 [] "bad request body";
  let env = make_env script in
  print_auth_result "auth_status"
    (Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None);
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 [] "{\"device_code\":\"d\"}";
  let env = make_env script in
  print_auth_result "auth_invalid"
    (Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"browser"
       ~answer:None);
  print_logs script;
  scenario "xai_pending_slow_denied";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev\",\"user_code\":\"X-1\",\"verification_uri\":\"https://auth.x.ai/activate\",\"verification_uri_complete\":\"https://auth.x.ai/activate?code=X-1\",\"interval\":2,\"expires_in\":600}";
  queue_http script 400 [] "{\"error\":\"authorization_pending\"}";
  queue_http script 400 [] "{\"error\":\"slow_down\"}";
  queue_http script 400 [] "{\"error\":\"access_denied\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll_pending" auth;
       print_poll "poll_slow" auth;
       print_poll "poll_denied" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "xai_expired_other_success";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev2\",\"user_code\":\"X-2\",\"verification_uri\":\"https://auth.x.ai/activate\",\"interval\":1,\"expires_in\":60}";
  queue_http script 400 [] "{\"error\":\"expired_token\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth -> print_poll "poll_expired" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "xai_float_interval_expires";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev2f\",\"user_code\":\"X-2F\",\"verification_uri\":\"https://auth.x.ai/activate\",\"interval\":1.5,\"expires_in\":600.5}";
  queue_http script 400 [] "{\"error\":\"authorization_pending\"}";
  queue_http script 200 []
    "{\"access_token\":\"x-access-f\",\"refresh_token\":\"x-refresh-f\",\"expires_in\":3600.5}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll_pending" auth;
       print_poll "poll_success" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev3\",\"user_code\":\"X-3\",\"verification_uri\":\"https://auth.x.ai/activate\"}";
  queue_http script 500 []
    "{\"error\":\"server_error\",\"error_description\":\"try later\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth -> print_poll "poll_other" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev4\",\"user_code\":\"X-4\",\"verification_uri\":\"https://auth.x.ai/activate\",\"interval\":3,\"expires_in\":900}";
  queue_http script 200 []
    "{\"access_token\":\"x-access\",\"refresh_token\":\"x-refresh\",\"expires_in\":3600}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll_success" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "xai_missing_tokens_timeout";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev5\",\"user_code\":\"X-5\",\"verification_uri\":\"https://auth.x.ai/activate\"}";
  queue_http script 200 [] "{\"refresh_token\":\"r\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth -> print_poll "poll_missing_access" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev6\",\"user_code\":\"X-6\",\"verification_uri\":\"https://auth.x.ai/activate\"}";
  queue_http script 200 [] "{\"access_token\":\"a\",\"expires_in\":0}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth -> print_poll "poll_missing_refresh" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"xdev7\",\"user_code\":\"X-7\",\"verification_uri\":\"https://auth.x.ai/activate\",\"expires_in\":1}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"xai" ~method_id:"device"
       ~answer:None
   with
   | Ok auth ->
       advance_now script 1000;
       print_poll "poll_timeout" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "openai_headless_failures";
  let script = fresh_script () in
  queue_http script 500 [] "boom";
  let env = make_env script in
  print_auth_result "auth_status"
    (Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-headless" ~answer:None);
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 [] "{\"device_auth_id\":\"da\"}";
  let env = make_env script in
  print_auth_result "auth_invalid"
    (Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-headless" ~answer:None);
  print_logs script;
  scenario "openai_headless_success";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_auth_id\":\"da1\",\"user_code\":\"UC1\",\"interval\":\"2\"}";
  queue_http script 403 [] "";
  let id_token =
    jwt_of_claims
      "{\"https://api.openai.com/auth\":{\"chatgpt_account_id\":\"acct-9\"}}"
  in
  queue_http script 200 []
    "{\"authorization_code\":\"code1\",\"code_verifier\":\"ver1\"}";
  queue_http script 200 []
    (Printf.sprintf
       "{\"access_token\":\"oa-access\",\"refresh_token\":\"oa-refresh\",\"expires_in\":7200,\"id_token\":\"%s\"}"
       id_token);
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-headless" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll_pending" auth;
       print_poll "poll_success" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "openai_headless_poll_failures";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_auth_id\":\"da2\",\"user_code\":\"UC2\",\"interval\":\"1\"}";
  queue_http script 404 [] "";
  queue_http script 200 [] "{\"authorization_code\":\"code2\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-headless" ~answer:None
   with
   | Ok auth ->
       print_poll "poll_pending" auth;
       print_poll "poll_missing_verifier" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_auth_id\":\"da3\",\"user_code\":\"UC3\"}";
  queue_http script 200 []
    "{\"authorization_code\":\"code3\",\"code_verifier\":\"ver3\"}";
  queue_http script 400 [] "{\"error\":\"invalid_grant\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-headless" ~answer:None
   with
   | Ok auth -> print_poll "poll_exchange_failed" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_auth_id\":\"da4\",\"user_code\":\"UC4\"}";
  queue_http script 200 []
    "{\"authorization_code\":\"code4\",\"code_verifier\":\"ver4\"}";
  queue_http script 200 [] "{\"access_token\":\"only-access\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-headless" ~answer:None
   with
   | Ok auth -> print_poll "poll_missing_refresh" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script


let section_codeflow () =
  section "codeflow";
  scenario "gitlab_authorize_failures";
  let script = fresh_script () in
  let env = make_env script in
  print_auth_result "auth_invalid_url"
    (Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:
         (answer_of
            [
              ("instanceUrl", js "not-a-url");
              ("clientId", js "custom-client-123456");
            ]));
  print_logs script;
  let script = fresh_script () in
  let env = make_env script in
  print_auth_result "auth_bundled_other_host"
    (Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:
         (answer_of
            [
              ("instanceUrl", js "https://gitlab.example.com");
              ( "clientId",
                js
                  "fd180700a8f9c5d5557aca231632dd0611a1135a3bb510a741d5a988a3394fa7" );
            ]));
  print_logs script;
  let script = fresh_script () in
  let occupant = occupy_port 8080 in
  let env = make_env script in
  print_auth_result "auth_inuse"
    (Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None);
  release_port occupant;
  print_logs script;
  scenario "gitlab_callback_success";
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  queue_http script 200 []
    "{\"access_token\":\"gl-access\",\"refresh_token\":\"gl-refresh\",\"expires_in\":7200,\"created_at\":1000}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let state = param_of_url auth.url "state" in
       let socks =
         [
           send_callback script 8080 "GET" ("/wrong?code=x&state=" ^ state) "";
           send_callback script 8080 "POST" ("/callback?code=x&state=" ^ state) "";
           send_callback script 8080 "GET" ("/callback?code=gl-code&state=" ^ state) "";
         ]
       in
       print_poll "poll" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "gitlab_state_error_duplicate";
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       let socks =
         [
           send_callback script 8080 "GET" "/callback?code=x&state=wrong" "";
         ]
       in
       print_poll "poll_state" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       let socks =
         [
           send_callback script 8080 "GET" ("/callback?error=access_denied&state=" ^ state) "";
         ]
       in
       print_poll "poll_error" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  queue_http script 200 []
    "{\"access_token\":\"gl-access2\",\"refresh_token\":\"gl-refresh2\",\"expires_in\":60}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       let socks =
         [
           send_callback script 8080 "GET" ("/callback?code=dup-code&state=" ^ state) "";
           send_callback script 8080 "GET" ("/callback?code=dup-code&state=" ^ state) "";
         ]
       in
       print_poll "poll_duplicate" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "gitlab_paste";
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  queue_http script 200 []
    "{\"access_token\":\"gl-paste-access\",\"refresh_token\":\"gl-paste-refresh\",\"expires_in\":120}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit" auth ("http://127.0.0.1:8080/callback?code=paste-code&state="
            ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit_error" auth ("http://127.0.0.1:8080/callback?error=access_denied&error_description=Nope&state="
            ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  queue_http script 200 []
    "{\"access_token\":\"gl-retry-access\",\"refresh_token\":\"gl-retry-refresh\",\"expires_in\":120}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit_wrong_state" auth "http://127.0.0.1:8080/callback?code=x&state=wrong";
       print_poll "poll_pending" auth;
       print_submit "submit_retry" auth ("http://127.0.0.1:8080/callback?code=retry-code&state="
            ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "gitlab_exchange_failures";
  let script = fresh_script () in
  script.getenv_table := [ ("GITLAB_OAUTH_CLIENT_ID", "env-client-123456") ];
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  queue_http script 400 []
    "{\"error\":\"invalid_grant\",\"error_description\":\"bad code\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:
         (answer_of [ ("instanceUrl", js "https://gitlab.example.com/group/") ])
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let state = param_of_url auth.url "state" in
       print_submit "submit" auth ("http://127.0.0.1:8080/callback?code=bad&state=" ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["gitlab-state-0123456789abcdef"; "gitlab-verifier-0123456789abcdefghijklmnopqr"];
  queue_http script 200 [] "{\"access_token\":\"only\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit_invalid" auth ("http://127.0.0.1:8080/callback?code=x&state=" ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "poe_callback_success";
  let script = fresh_script () in
  queue_random ["poe-state-0123456789abcdef"; "poe-verifier-0123456789abcdefghijklmnopqrstuv"];
  queue_http script 200 [] "{\"api_key\":\"poe-key\",\"expires_in\":null}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"poe" ~method_id:"browser"
       ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script port "GET" ("/callback?code=poe-code&state=" ^ state ^ "&iss=https%3A%2F%2Fpoe.com") "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "poe_callback_failures";
  let script = fresh_script () in
  queue_random ["poe-state-0123456789abcdef"; "poe-verifier-0123456789abcdefghijklmnopqrstuv"];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"poe" ~method_id:"browser"
       ~answer:None
   with
   | Ok auth ->
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script port "GET" ("/callback?code=x&state=" ^ state ^ "&iss=https%3A%2F%2Fevil.example") "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["poe-state-0123456789abcdef"; "poe-verifier-0123456789abcdefghijklmnopqrstuv"];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"poe" ~method_id:"browser"
       ~answer:None
   with
   | Ok auth ->
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script port "GET" ("/callback?error=access_denied&state=" ^ state) "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "poe_exchange_failures";
  let poe_exchange label status body =
    let script = fresh_script () in
    queue_random ["poe-state-0123456789abcdef"; "poe-verifier-0123456789abcdefghijklmnopqrstuv"];
    queue_http script status [] body;
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"poe" ~method_id:"browser"
         ~answer:None
     with
     | Ok auth ->
         let state = param_of_url auth.url "state" in
         print_submit label auth ("http://127.0.0.1:9/callback?code=secret-code&state="
              ^ state);
          print_poll "poll" auth;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  poe_exchange "submit_detail_redacted" 400
    "{\"detail\":\"bad secret-code or cG9lLXZlcmlmaWVyLTAxMjM0NTY3ODlhYmNkZWZnaGlqa2xtbm9wcXJzdHV2\"}";
  poe_exchange "submit_detail_safe" 400 "{\"detail\":\"try again\"}";
  poe_exchange "submit_invalid_key" 200 "{\"api_key\":\" has space\"}";
  poe_exchange "submit_expires_huge" 200
    "{\"api_key\":\"poe-key\",\"expires_in\":8640000000001}";
  poe_exchange "submit_expires_value" 200
    "{\"api_key\":\"poe-key\",\"expires_in\":60}";
  scenario "snowflake_authorize";
  let script = fresh_script () in
  let env = make_env script in
  print_auth_result "auth_missing_account"
    (Oauth_exec.authorize env ~integration_id:"snowflake-cortex"
       ~method_id:"browser" ~answer:None);
  print_logs script;
  let script = fresh_script () in
  queue_random ["snow-state-0123456789abcdef"; "snow-verifier-0123456789abcdefghijklmnopqrstu"];
  queue_http script 200 []
    "{\"access_token\":\"snow-access\",\"refresh_token\":\"snow-refresh\",\"expires_in\":3600}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"snowflake-cortex"
       ~method_id:"browser"
       ~answer:
         (answer_of
            [ ("account", js "ACME"); ("role", js "analyst") ])
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script port "GET" ("/callback?code=snow-code&state=" ^ state) "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["snow-state-0123456789abcdef"; "snow-verifier-0123456789abcdefghijklmnopqrstu"];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"snowflake-cortex"
       ~method_id:"browser"
       ~answer:
         (answer_of
            [
              ("account", js "acme.eu-west");
              ("role", js "data analyst+lead");
            ])
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let state = param_of_url auth.url "state" in
       print_submit "submit_error" auth ("http://127.0.0.1:9/callback?error=access_denied&error_description=Nope&state="
            ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "snowflake_callback_exchange_failures";
  let script = fresh_script () in
  queue_random ["snow-state-0123456789abcdef"; "snow-verifier-0123456789abcdefghijklmnopqrstu"];
  queue_http script 200 []
    "{\"access_token\":\"snow-access2\",\"refresh_token\":\"snow-refresh2\",\"expires_in\":60}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"snowflake-cortex"
       ~method_id:"browser"
       ~answer:(answer_of [ ("account", js "acme") ])
   with
   | Ok auth ->
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       let socks =
         [
           send_callback script port "GET" ("/callback?code=dup-code&state=" ^ state) "";
           send_callback script port "GET" ("/callback?code=dup-code&state=" ^ state) "";
         ]
       in
       print_poll "poll_duplicate" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["snow-state-0123456789abcdef"; "snow-verifier-0123456789abcdefghijklmnopqrstu"];
  queue_http script 400 []
    "{\"error\":\"invalid_grant\",\"error_description\":\"bad code\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"snowflake-cortex"
       ~method_id:"browser"
       ~answer:(answer_of [ ("account", js "acme") ])
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit_token_error" auth ("http://127.0.0.1:9/callback?code=bad&state=" ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random ["snow-state-0123456789abcdef"; "snow-verifier-0123456789abcdefghijklmnopqrstu"];
  queue_http script 200 [] "{\"access_token\":\"only\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"snowflake-cortex"
       ~method_id:"browser"
       ~answer:(answer_of [ ("account", js "acme") ])
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit_missing_refresh" auth ("http://127.0.0.1:9/callback?code=x&state=" ^ state);
        print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script


let chatgpt_token_body scope id_token =
  Printf.sprintf
    "{\"access_token\":\"cg-access\",\"refresh_token\":\"cg-refresh\",\"expires_in\":3600,\"scope\":\"%s\",\"id_token\":\"%s\"}"
    scope id_token

let section_browser () =
  section "browser";
  scenario "chatgpt_fresh_success";
  let script = fresh_script () in
  queue_random
    [
      "0123456789abcdef";
      "chatgpt-verifier-0123456789abcdefghijklmnop";
      "chatgpt-state-0123456789abcdef";
      "nonce";
    ];
  queue_http script 200 []
    (chatgpt_token_body "openid chatgpt.tokens.use.direct"
       chatgpt_token);
  queue_http script 200 [] jwks_json;
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-token-sharing" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script port "GET" ("/auth/callback?code=cg-code&state=" ^ state ^ "&client_id=client-abc") "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "chatgpt_reconnect_success";
  let script = fresh_script () in
  script.storage :=
    [
      ("chatgpt-agent-host-id", Json.String "urn:uuid:seeded-host");
      ( "chatgpt-expired-clients",
        Json.Array [ Json.String "client-abc"; Json.String "other" ] );
    ];
  script.active :=
    [
      ( "openai",
        Some
          (Credential.OAuth
             {
               method_id = "chatgpt-token-sharing";
               refresh = "old-refresh";
               access = "old-access";
               expires = 1;
               metadata =
                 Some
                   [
                     ("clientID", Json.String "client-abc");
                     ("email", Json.String "user@example.com");
                   ];
             }) );
    ];
  queue_random
    [
      "chatgpt-verifier-0123456789abcdefghijklmnop";
      "chatgpt-state-0123456789abcdef";
      "nonce";
    ];
  queue_http script 200 []
    (chatgpt_token_body "chatgpt.tokens.use.direct" chatgpt_token);
  queue_http script 200 [] jwks_json;
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-token-sharing" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script port "GET" ("/auth/callback?code=cg-code2&state=" ^ state ^ "&client_id=client-abc") "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "chatgpt_callback_failures";
  let chatgpt_callback label target_of_state =
    let script = fresh_script () in
    script.storage :=
      [ ("chatgpt-agent-host-id", Json.String "urn:uuid:seeded-host") ];
    queue_random
      [
        "chatgpt-verifier-0123456789abcdefghijklmnop";
        "chatgpt-state-0123456789abcdef";
        "nonce";
      ];
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"openai"
         ~method_id:"chatgpt-token-sharing" ~answer:None
     with
     | Ok auth ->
         let port = port_of_url auth.url in
         let state = param_of_url auth.url "state" in
         let socks =
           [ send_callback script port "GET" (target_of_state state) "" ]
         in
         print_poll label auth;
         List.iter (fun (_, sock) -> read_respond script sock) socks;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  chatgpt_callback "poll_cancelled" (fun state ->
      "/auth/callback?error=access_denied&state=" ^ state);
  chatgpt_callback "poll_error" (fun state ->
      "/auth/callback?error=server_error&error_description=Boom&state="
      ^ state);
  chatgpt_callback "poll_missing_code" (fun state ->
      "/auth/callback?state=" ^ state);
  chatgpt_callback "poll_wrong_state" (fun _state ->
      "/auth/callback?code=x&state=wrong&client_id=client-abc");
  scenario "chatgpt_client_failures";
  let chatgpt_submit label client_param token_body jwks =
    let script = fresh_script () in
    script.storage :=
      [ ("chatgpt-agent-host-id", Json.String "urn:uuid:seeded-host") ];
    queue_random
      [
        "chatgpt-verifier-0123456789abcdefghijklmnop";
        "chatgpt-state-0123456789abcdef";
        "nonce";
      ];
    (match token_body with
     | Some body -> queue_http script 200 [] body
     | None -> ());
    (match jwks with
     | Some body -> queue_http script 200 [] body
     | None -> ());
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"openai"
         ~method_id:"chatgpt-token-sharing" ~answer:None
     with
     | Ok auth ->
         let state = param_of_url auth.url "state" in
         print_submit label auth
           ("http://127.0.0.1:9/auth/callback?code=cg-code&state="
           ^ state ^ client_param);
         print_poll "poll" auth;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  chatgpt_submit "submit_missing_client" "" None None;
  chatgpt_submit "submit_scope_missing" "&client_id=client-abc"
    (Some (chatgpt_token_body "openid" chatgpt_token))
    None;
  chatgpt_submit "submit_id_missing" "&client_id=client-abc"
    (Some
       "{\"access_token\":\"a\",\"refresh_token\":\"r\",\"scope\":\"chatgpt.tokens.use.direct\"}")
    None;
  chatgpt_submit "submit_jwks_failure" "&client_id=client-abc"
    (Some
       (chatgpt_token_body "chatgpt.tokens.use.direct" chatgpt_token))
    (Some "{\"keys\":[]}");
  chatgpt_submit "submit_bad_aud" "&client_id=client-abc"
    (Some
       (chatgpt_token_body "chatgpt.tokens.use.direct"
          chatgpt_token_bad_aud))
    (Some jwks_json);
  scenario "chatgpt_client_mismatch";
  let script = fresh_script () in
  script.storage :=
    [
      ("chatgpt-agent-host-id", Json.String "urn:uuid:seeded-host");
      ( "chatgpt-expired-clients",
        Json.Array [ Json.String "client-abc" ] );
    ];
  script.active :=
    [
      ( "openai",
        Some
          (Credential.OAuth
             {
               method_id = "chatgpt-token-sharing";
               refresh = "old-refresh";
               access = "old-access";
               expires = 1;
               metadata = Some [ ("clientID", Json.String "client-abc") ];
             }) );
    ];
  queue_random
    [
      "chatgpt-verifier-0123456789abcdefghijklmnop";
      "chatgpt-state-0123456789abcdef";
      "nonce";
    ];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-token-sharing" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let state = param_of_url auth.url "state" in
       print_submit "submit" auth
         ("http://127.0.0.1:9/auth/callback?code=x&state=" ^ state
        ^ "&client_id=other-client");
       print_poll "poll" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "openai_browser_success";
  let script = fresh_script () in
  queue_random
    [
      "browser-verifier-0123456789abcdefghijklmnop";
      "browser-state-0123456789abcdef";
    ];
  let id_token =
    jwt_of_claims
      "{\"https://api.openai.com/auth\":{\"chatgpt_account_id\":\"acct-1\"}}"
  in
  queue_http script 200 []
    (Printf.sprintf
       "{\"access_token\":\"br-access\",\"refresh_token\":\"br-refresh\",\"expires_in\":3600,\"id_token\":\"%s\"}"
       id_token);
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-browser" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script 1455 "GET" ("/auth/callback?code=br-code&state=" ^ state) "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "openai_browser_failures";
  let browser_callback label target_of_state =
    let script = fresh_script () in
    queue_random
      [
        "browser-verifier-0123456789abcdefghijklmnop";
        "browser-state-0123456789abcdef";
      ];
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"openai"
         ~method_id:"chatgpt-browser" ~answer:None
     with
     | Ok auth ->
         let state = param_of_url auth.url "state" in
         let socks =
           [ send_callback script 1455 "GET" (target_of_state state) "" ]
         in
         print_poll label auth;
         List.iter (fun (_, sock) -> read_respond script sock) socks;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  browser_callback "poll_cancelled" (fun state ->
      "/auth/callback?error=access_denied&state=" ^ state);
  browser_callback "poll_error" (fun state ->
      "/auth/callback?error=server_error&state=" ^ state);
  browser_callback "poll_wrong_state" (fun _state ->
      "/auth/callback?code=x&state=wrong");
  scenario "openai_browser_exchange_paste";
  let script = fresh_script () in
  queue_random
    [
      "browser-verifier-0123456789abcdefghijklmnop";
      "browser-state-0123456789abcdef";
    ];
  queue_http script 400 [] "{\"error\":\"invalid_grant\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-browser" ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit" auth
         ("http://localhost:1455/auth/callback?code=bad&state=" ^ state);
       print_poll "poll_exchange_failed" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random
    [
      "browser-verifier-0123456789abcdefghijklmnop";
      "browser-state-0123456789abcdef";
    ];
  queue_http script 200 []
    "{\"access_token\":\"br-access2\",\"refresh_token\":\"br-refresh2\",\"expires_in\":60}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-browser" ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       print_submit "submit_paste" auth
         ("http://localhost:1455/auth/callback?code=paste&state=" ^ state);
       print_poll "poll_paste" auth;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "openai_browser_fallback";
  let script = fresh_script () in
  let occupant = occupy_port 1455 in
  script.on_http :=
    Some
      (fun request ->
        if request.url = "http://localhost:1455/cancel" then
          release_port occupant);
  queue_random
    [
      "browser-verifier-0123456789abcdefghijklmnop";
      "browser-state-0123456789abcdef";
    ];
  queue_http script 200 [] "";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-browser" ~answer:None
   with
   | Ok auth ->
       out "auth_retry" ("ok(" ^ auth_str auth ^ ")");
       auth.cancel ()
   | Error message -> out "auth_retry" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  let occupant = occupy_port 1455 in
  queue_random
    [
      "browser-verifier-0123456789abcdefghijklmnop";
      "browser-state-0123456789abcdef";
    ];
  queue_http script 200 [] "";
  queue_http script 200 [] "";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-browser" ~answer:None
   with
   | Ok auth ->
       out "auth_1457" ("ok(" ^ auth_str auth ^ ")");
       auth.cancel ()
   | Error message -> out "auth_1457" ("error(" ^ q message ^ ")"));
  release_port occupant;
  print_logs script;
  let script = fresh_script () in
  let occupant1 = occupy_port 1455 in
  let occupant2 = occupy_port 1457 in
  queue_random
    [
      "browser-verifier-0123456789abcdefghijklmnop";
      "browser-state-0123456789abcdef";
    ];
  queue_http script 200 [] "";
  queue_http script 200 [] "";
  let env = make_env script in
  print_auth_result "auth_all_busy"
    (Oauth_exec.authorize env ~integration_id:"openai"
       ~method_id:"chatgpt-browser" ~answer:None);
  release_port occupant1;
  release_port occupant2;
  print_logs script;
  scenario "google_success_reconsent";
  let script = fresh_script () in
  script.storage := [ ("google-ai-plan-reconsent", Json.Bool true) ];
  queue_random
    [
      "google-nonce-0123456789abcdef";
      "google-verifier-0123456789abcdefghijklmnopq";
      "google-state-0123456789abcdef";
      "google-jti-0123456789abcdef";
    ];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"google-ai-plan"
       ~method_id:"google" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       let nonce = param_of_url auth.url "nonce" in
       let id_token =
         jwt_of_claims
           ("{\"iss\":\"https://accounts.google.com\",\"aud\":\"680186431664-n77kagmc2shlutibutg718v"
            ^ "dv027dpl1.apps.googleusercontent.com\",\"nonce\":\""
            ^ nonce
            ^ "\",\"exp\":2000000000,\"email\":\"user@example.com\",\"sub\":\"sub-1\"}")
       in
       queue_http script 200 [ ("dpop-nonce", "nonce-1") ]
         (Printf.sprintf
            "{\"access_token\":\"g-access\",\"refresh_token\":\"g-refresh\",\"expires_in\":3600,\"id_token\":\"%s\",\"scope\":\"openid https://www.googleapis.com/auth/generative-language.peruserquota\"}"
            id_token);
       queue_http script 200 [ ("dpop-nonce", "nonce-2") ]
         "{\"access_token\":\"g-access2\",\"expires_in\":7200}";
       let socks =
         [
           send_callback script port "GET"
             "/oauth2callback?code=wrong&state=wrong" "";
           send_callback script port "GET"
             ("/oauth2callback?code=g-code&state=" ^ state) "";
         ]
       in
       print_poll "poll" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "google_exchange_failures";
  let google_submit label body =
    let script = fresh_script () in
    queue_random
      [
        "google-nonce-0123456789abcdef";
        "google-verifier-0123456789abcdefghijklmnopq";
        "google-state-0123456789abcdef";
        "google-jti-0123456789abcdef";
      ];
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"google-ai-plan"
         ~method_id:"google" ~answer:None
     with
     | Ok auth ->
         let state = param_of_url auth.url "state" in
         let nonce = param_of_url auth.url "nonce" in
         let body = body nonce in
         (match body with
          | Some (status, text) -> queue_http script status [] text
          | None -> ());
         print_submit label auth
           ("http://127.0.0.1:9/oauth2callback?code=g-code&state="
           ^ state);
         print_poll "poll" auth;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  google_submit "submit_missing_refresh" (fun nonce ->
      let id_token =
        jwt_of_claims
          ("{\"iss\":\"https://accounts.google.com\",\"aud\":\"680186431664-n77kagmc2shlutibutg718v"
           ^ "dv027dpl1.apps.googleusercontent.com\",\"nonce\":\""
           ^ nonce ^ "\",\"exp\":2000000000}")
      in
      Some
        ( 200,
          Printf.sprintf
            "{\"access_token\":\"g-access\",\"id_token\":\"%s\",\"scope\":\"https://www.googleapis.com/auth/generative-language.peruserquota\"}"
            id_token ));
  google_submit "submit_missing_id" (fun _nonce ->
      Some
        ( 200,
          "{\"access_token\":\"g-access\",\"refresh_token\":\"g-refresh\",\"scope\":\"https://www.googleapis.com/auth/generative-language.peruserquota\"}" ));
  google_submit "submit_scope_missing" (fun nonce ->
      let id_token =
        jwt_of_claims
          ("{\"iss\":\"https://accounts.google.com\",\"aud\":\"680186431664-n77kagmc2shlutibutg718v"
           ^ "dv027dpl1.apps.googleusercontent.com\",\"nonce\":\""
           ^ nonce ^ "\",\"exp\":2000000000}")
      in
      Some
        ( 200,
          Printf.sprintf
            "{\"access_token\":\"g-access\",\"refresh_token\":\"g-refresh\",\"id_token\":\"%s\",\"scope\":\"openid\"}"
            id_token ));
  google_submit "submit_claims_invalid" (fun _nonce ->
      let id_token =
        jwt_of_claims
          "{\"iss\":\"https://evil.example\",\"aud\":\"x\",\"nonce\":\"y\",\"exp\":2000000000}"
      in
      Some
        ( 200,
          Printf.sprintf
            "{\"access_token\":\"g-access\",\"refresh_token\":\"g-refresh\",\"id_token\":\"%s\",\"scope\":\"https://www.googleapis.com/auth/generative-language.peruserquota\"}"
            id_token ));
  google_submit "submit_token_failure" (fun _nonce ->
      Some (400, "{\"error\":\"invalid_grant\"}"));
  scenario "google_callback_failures";
  let google_callback label target_of_state =
    let script = fresh_script () in
    queue_random
      [
        "google-nonce-0123456789abcdef";
        "google-verifier-0123456789abcdefghijklmnopq";
        "google-state-0123456789abcdef";
      ];
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"google-ai-plan"
         ~method_id:"google" ~answer:None
     with
     | Ok auth ->
         let port = port_of_url auth.url in
         let state = param_of_url auth.url "state" in
         let socks =
           [ send_callback script port "GET" (target_of_state state) "" ]
         in
         print_poll label auth;
         List.iter (fun (_, sock) -> read_respond script sock) socks;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  google_callback "poll_cancelled" (fun state ->
      "/oauth2callback?error=access_denied&state=" ^ state);
  google_callback "poll_error" (fun state ->
      "/oauth2callback?error=server_error&state=" ^ state);
  google_callback "poll_missing_code" (fun state ->
      "/oauth2callback?state=" ^ state)


let litellm_contract issuer =
  Printf.sprintf
    "{\"contract_version\":1,\"issuer\":\"%s\",\"code_challenge_methods_supported\":[\"S256\"],\"authorization_endpoint\":\"https://lite.example.com/oauth/authorize\",\"token_endpoint\":\"https://lite.example.com/oauth/token\",\"registration_endpoint\":\"https://lite.example.com/oauth/register\",\"revocation_endpoint\":\"https://lite.example.com/oauth/revoke\",\"resource\":\"https://lite.example.com/mcp\"}"
    issuer

let section_gateway () =
  section "gateway";
  scenario "litellm_contract_failures";
  let litellm_auth_error label setup =
    let script = fresh_script () in
    setup script;
    let env = make_env script in
    print_auth_result label
      (Oauth_exec.authorize env ~integration_id:"litellm"
         ~method_id:"browser"
         ~answer:(answer_of [ ("baseURL", js "https://lite.example.com") ]));
    print_logs script
  in
  let script = fresh_script () in
  let env = make_env script in
  print_auth_result "auth_no_root"
    (Oauth_exec.authorize env ~integration_id:"litellm"
       ~method_id:"browser" ~answer:None);
  print_logs script;
  litellm_auth_error "auth_unreachable" (fun script ->
      queue_http_error script "connection refused");
  litellm_auth_error "auth_too_old_status" (fun script ->
      queue_http script 404 [] "not found");
  litellm_auth_error "auth_invalid_version" (fun script ->
      queue_http script 200 []
        "{\"contract_version\":2,\"issuer\":\"https://lite.example.com\"}");
  litellm_auth_error "auth_no_s256" (fun script ->
      queue_http script 200 []
        "{\"contract_version\":1,\"issuer\":\"https://lite.example.com\",\"code_challenge_methods_supported\":[\"plain\"]}");
  litellm_auth_error "auth_issuer_mismatch" (fun script ->
      queue_http script 200 []
        (litellm_contract "https://other.example.com"));
  litellm_auth_error "auth_foreign_endpoint" (fun script ->
      queue_http script 200 []
        "{\"contract_version\":1,\"issuer\":\"https://lite.example.com\",\"code_challenge_methods_supported\":[\"S256\"],\"authorization_endpoint\":\"https://evil.example.com/oauth/authorize\",\"token_endpoint\":\"https://lite.example.com/oauth/token\",\"registration_endpoint\":\"https://lite.example.com/oauth/register\",\"revocation_endpoint\":\"https://lite.example.com/oauth/revoke\",\"resource\":\"https://lite.example.com/mcp\"}");
  litellm_auth_error "auth_registration_failure" (fun script ->
      queue_random
        [
          "litellm-state-0123456789abcdef";
          "litellm-verifier-0123456789abcdefghijklmnop";
        ];
      queue_http script 200 []
        (litellm_contract "https://lite.example.com");
      queue_http script 400 []
        "{\"error\":\"invalid_client\",\"error_description\":\"no registration\"}");
  litellm_auth_error "auth_registration_no_client" (fun script ->
      queue_random
        [
          "litellm-state-0123456789abcdef";
          "litellm-verifier-0123456789abcdefghijklmnop";
        ];
      queue_http script 200 []
        (litellm_contract "https://lite.example.com");
      queue_http script 200 [] "{}");
  scenario "litellm_root_precedence";
  let script = fresh_script () in
  script.litellm_base := Some "https://lite.example.com/v1/";
  script.getenv_table := [ ("LITELLM_BASE_URL", "https://env.example.com") ];
  queue_http_error script "connection refused";
  let env = make_env script in
  print_auth_result "auth"
    (Oauth_exec.authorize env ~integration_id:"litellm"
       ~method_id:"browser"
       ~answer:
         (answer_of [ ("baseURL", js "https://answer.example.com") ]));
  print_logs script;
  scenario "litellm_success";
  let litellm_setup script =
    queue_random
      [
        "litellm-state-0123456789abcdef";
        "litellm-verifier-0123456789abcdefghijklmnop";
      ];
    queue_http script 200 []
      (litellm_contract "https://lite.example.com");
    queue_http script 200 [] "{\"client_id\":\"lite-client\"}"
  in
  let script = fresh_script () in
  litellm_setup script;
  queue_http script 200 []
    "{\"access_token\":\"lite-access\",\"refresh_token\":\"lite-refresh\",\"expires_in\":3600,\"user_id\":\"user-1\",\"team_id\":\"team-1\"}";
  queue_http script 200 []
    "{\"team_info\":{\"team_alias\":\"Alpha Team\"}}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"litellm"
       ~method_id:"browser"
       ~answer:(answer_of [ ("baseURL", js "https://lite.example.com/v1") ])
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       callback_poll script auth
         [ send_callback script port "GET" ("/callback?code=lite-code&state=" ^ state) "" ];
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "litellm_callback_failures";
  let litellm_callback label target_of_state =
    let script = fresh_script () in
    litellm_setup script;
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"litellm"
         ~method_id:"browser"
         ~answer:
           (answer_of [ ("baseURL", js "https://lite.example.com") ])
     with
     | Ok auth ->
         let port = port_of_url auth.url in
         let state = param_of_url auth.url "state" in
         let socks =
           [ send_callback script port "GET" (target_of_state state) "" ]
         in
         print_poll label auth;
         List.iter (fun (_, sock) -> read_respond script sock) socks;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  litellm_callback "poll_wrong_state" (fun _state ->
      "/callback?code=x&state=wrong");
  litellm_callback "poll_error" (fun state ->
      "/callback?error=access_denied&state=" ^ state);
  litellm_callback "poll_missing_code" (fun state ->
      "/callback?state=" ^ state);
  let script = fresh_script () in
  litellm_setup script;
  queue_http script 200 []
    "{\"access_token\":\"lite-access2\",\"refresh_token\":\"lite-refresh2\",\"expires_in\":60}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"litellm"
       ~method_id:"browser"
       ~answer:(answer_of [ ("baseURL", js "https://lite.example.com") ])
   with
   | Ok auth ->
       let port = port_of_url auth.url in
       let state = param_of_url auth.url "state" in
       let socks =
         [
           send_callback script port "GET"
             ("/callback?code=dup-code&state=" ^ state) "";
           send_callback script port "GET"
             ("/callback?code=dup-code&state=" ^ state) "";
         ]
       in
       print_poll "poll_duplicate" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "litellm_exchange_paste";
  let litellm_submit label token_body paste_of_state =
    let script = fresh_script () in
    litellm_setup script;
    (match token_body with
     | Some body -> queue_http script 200 [] body
     | None -> ());
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"litellm"
         ~method_id:"browser"
         ~answer:
           (answer_of [ ("baseURL", js "https://lite.example.com") ])
     with
     | Ok auth ->
         let state = param_of_url auth.url "state" in
         print_submit label auth (paste_of_state state);
         print_poll "poll" auth;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  litellm_submit "submit_invalid_token"
    (Some "{\"access_token\":\"only\"}")
    (fun state ->
      "http://127.0.0.1:9/callback?code=x&state=" ^ state);
  litellm_submit "submit_paste"
    (Some
       "{\"access_token\":\"lite-access3\",\"refresh_token\":\"lite-refresh3\",\"expires_in\":120}")
    (fun state ->
      "http://127.0.0.1:9/callback?code=paste&state=" ^ state);
  litellm_submit "submit_provider_error" None (fun state ->
      "http://127.0.0.1:9/callback?error=access_denied&error_description=Nope&state="
      ^ state);
  scenario "digitalocean_inuse_success";
  let script = fresh_script () in
  let occupant = occupy_port 1456 in
  queue_random [ "do-state-0123456789abcdef" ];
  let env = make_env script in
  print_auth_result "auth_inuse"
    (Oauth_exec.authorize env ~integration_id:"digitalocean"
       ~method_id:"browser" ~answer:None);
  release_port occupant;
  print_logs script;
  let script = fresh_script () in
  queue_random [ "do-state-0123456789abcdef" ];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"digitalocean"
       ~method_id:"browser" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       let state = param_of_url auth.url "state" in
       let socks =
         [
           send_callback script 1456 "GET" "/auth/callback" "";
           send_callback script 1456 "POST" "/auth/token"
             (Printf.sprintf
                "{\"access_token\":\"do-access\",\"state\":\"%s\",\"expires_in\":\"3600abc\"}"
                state);
         ]
       in
       print_poll "poll" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "digitalocean_failures";
  let do_token label body_of_state =
    let script = fresh_script () in
    queue_random [ "do-state-0123456789abcdef" ];
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"digitalocean"
         ~method_id:"browser" ~answer:None
     with
     | Ok auth ->
         let state = param_of_url auth.url "state" in
         let socks =
           [
             send_callback script 1456 "POST" "/auth/token"
               (body_of_state state);
           ]
         in
         print_poll label auth;
         List.iter (fun (_, sock) -> read_respond script sock) socks;
         auth.cancel ()
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  do_token "poll_token_error" (fun state ->
      Printf.sprintf
        "{\"error\":\"access_denied\",\"error_description\":\"Nope\",\"state\":\"%s\"}"
        state);
  do_token "poll_wrong_state" (fun _state ->
      "{\"access_token\":\"do-access\",\"state\":\"wrong\"}");
  do_token "poll_missing_access" (fun state ->
      Printf.sprintf "{\"state\":\"%s\"}" state);
  do_token "poll_expires_default" (fun state ->
      Printf.sprintf
        "{\"access_token\":\"do-access2\",\"state\":\"%s\",\"expires_in\":\"abc\"}"
        state);
  let script = fresh_script () in
  queue_random [ "do-state-0123456789abcdef" ];
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"digitalocean"
       ~method_id:"browser" ~answer:None
   with
   | Ok auth ->
       let state = param_of_url auth.url "state" in
       let socks =
         [
           send_callback script 1456 "GET" "/wrong" "";
           send_callback script 1456 "POST" "/auth/token"
             (Printf.sprintf
                "{\"access_token\":\"do-access3\",\"state\":\"%s\",\"expires_in\":\"60\"}"
                state);
         ]
       in
       print_poll "poll_wrong_path" auth;
       List.iter (fun (_, sock) -> read_respond script sock) socks;
       auth.cancel ()
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "console_authorize_failures";
  let script = fresh_script () in
  let env = make_env script in
  print_auth_result "auth_invalid_server"
    (Oauth_exec.authorize env ~integration_id:"opencode"
       ~method_id:"device"
       ~answer:(answer_of [ ("server", js "ftp://console.example.com") ]));
  print_logs script;
  let script = fresh_script () in
  queue_http script 500 [] "boom";
  let env = make_env script in
  print_auth_result "auth_device_failure"
    (Oauth_exec.authorize env ~integration_id:"opencode"
       ~method_id:"device" ~answer:None);
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 [] "{\"device_code\":\"dc\"}";
  let env = make_env script in
  print_auth_result "auth_invalid_body"
    (Oauth_exec.authorize env ~integration_id:"opencode"
       ~method_id:"device" ~answer:None);
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"dc\",\"user_code\":\"UC\",\"verification_uri_complete\":\"ftp://evil.example/x\",\"interval\":5,\"expires_in\":600}";
  let env = make_env script in
  print_auth_result "auth_verification_bad"
    (Oauth_exec.authorize env ~integration_id:"opencode"
       ~method_id:"device" ~answer:None);
  print_logs script;
  scenario "console_poll_gating";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"device_code\":\"dc1\",\"user_code\":\"UC1\",\"verification_uri_complete\":\"device?code=1\",\"interval\":5,\"expires_in\":600}";
  queue_http script 200 [] "{\"error\":\"authorization_pending\"}";
  queue_http script 200 [] "{\"error\":\"slow_down\"}";
  queue_http script 200 [] "{\"error\":\"access_denied\"}";
  let env = make_env script in
  (match
     Oauth_exec.authorize env ~integration_id:"opencode"
       ~method_id:"device" ~answer:None
   with
   | Ok auth ->
       out "auth" ("ok(" ^ auth_str auth ^ ")");
       print_poll "poll_immediate" auth;
       advance_now script 5000;
       print_poll "poll_pending" auth;
       advance_now script 5000;
       print_poll "poll_slow" auth;
       advance_now script 10000;
       print_poll "poll_failed" auth
   | Error message -> out "auth" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "console_settle";
  let console_settle label token_body user_status user_body orgs_status
      orgs_body =
    let script = fresh_script () in
    queue_http script 200 []
      "{\"device_code\":\"dc2\",\"user_code\":\"UC2\",\"verification_uri_complete\":\"https://opencode.ai/console/device\",\"interval\":5,\"expires_in\":600}";
    queue_http script 200 [] token_body;
    queue_http script user_status [] user_body;
    queue_http script orgs_status [] orgs_body;
    let env = make_env script in
    (match
       Oauth_exec.authorize env ~integration_id:"opencode"
         ~method_id:"device" ~answer:None
     with
     | Ok auth ->
         advance_now script 5000;
         print_poll label auth
     | Error message -> out "auth" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  console_settle "poll_org_scoped"
    "{\"access_token\":\"con-access\",\"refresh_token\":\"con-refresh\",\"expires_in\":3600,\"org_id\":\"org-b\"}"
    200 "{\"id\":\"acct-1\",\"email\":\"user@example.com\"}" 200
    "[{\"id\":\"org-a\",\"name\":\"Alpha\"},{\"id\":\"org-b\",\"name\":\"Beta\"}]";
  console_settle "poll_org_missing"
    "{\"access_token\":\"con-access\",\"refresh_token\":\"con-refresh\",\"expires_in\":3600,\"org_id\":\"missing\"}"
    200 "{\"id\":\"acct-1\",\"email\":\"user@example.com\"}" 200
    "[{\"id\":\"org-a\",\"name\":\"Alpha\"}]";
  console_settle "poll_org_sorted"
    "{\"access_token\":\"con-access\",\"refresh_token\":\"con-refresh\",\"expires_in\":3600}"
    200 "{\"id\":\"acct-1\",\"email\":\"user@example.com\"}" 200
    "[{\"id\":\"org-b\",\"name\":\"Beta\"},{\"id\":\"org-a\",\"name\":\"Alpha\"},{\"id\":\"org-c\",\"name\":\"Alpha\"}]";
  console_settle "poll_personal"
    "{\"access_token\":\"con-access\",\"refresh_token\":\"con-refresh\",\"expires_in\":3600}"
    200 "{\"id\":\"acct-1\",\"email\":\"user@example.com\"}" 200 "[]";
  console_settle "poll_user_failure"
    "{\"access_token\":\"con-access\",\"refresh_token\":\"con-refresh\",\"expires_in\":3600}"
    500 "boom" 200 "[]"


let attempt_str (attempt : Auth_login.attempt) =
  Printf.sprintf
    "attempt(id=%s,url=%s,instructions=%s,mode=%s,paste=%s,notice=%s,created=%d,expires=%d)"
    (q attempt.attempt_id)
    (q (normalize_ports attempt.url))
    (q attempt.instructions) (q attempt.mode)
    (if attempt.paste then "true" else "false")
    (oq attempt.notice) attempt.created_ms attempt.expires_ms

let print_connect label = function
  | Ok attempt -> out label ("ok(" ^ attempt_str attempt ^ ")")
  | Error message -> out label ("error(" ^ q message ^ ")")

let print_status label = function
  | Ok Auth_login.Pending -> out label "pending"
  | Ok Auth_login.Complete -> out label "complete"
  | Ok (Auth_login.Failed message) ->
      out label ("failed(" ^ q message ^ ")")
  | Ok Auth_login.Expired -> out label "expired"
  | Error message -> out label ("error(" ^ q message ^ ")")

let print_command_connect label = function
  | Ok (attempt : Auth_login.command_attempt) ->
      out label
        (Printf.sprintf "ok(command(id=%s,created=%d,expires=%d))"
           (q attempt.command_attempt_id) attempt.command_created_ms
           attempt.command_expires_ms)
  | Error message -> out label ("error(" ^ q message ^ ")")

let print_command_status label = function
  | Ok (Auth_login.Command_pending message) ->
      out label ("pending(" ^ oq message ^ ")")
  | Ok Auth_login.Command_complete -> out label "complete"
  | Ok (Auth_login.Command_failed message) ->
      out label ("failed(" ^ q message ^ ")")
  | Ok Auth_login.Command_expired -> out label "expired"
  | Error message -> out label ("error(" ^ q message ^ ")")

let section_executor () =
  section "executor";
  scenario "connect_unsupported";
  let script = fresh_script () in
  let env = make_env script in
  let exec = Oauth_exec.create env in
  print_connect "connect"
    (exec.oauth_connect ~integration_id:"unknown" ~method_id:"browser"
       ~answer:None ~label:None);
  print_logs script;
  scenario "connect_copilot_label_success";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"UC\",\"device_code\":\"dc\",\"interval\":1}";
  queue_http script 200 [] "{\"access_token\":\"cop-access\"}";
  queue_http script 200 [] "{\"chat_enabled\":true}";
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match
     exec.oauth_connect ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None ~label:(Some "My Label")
   with
   | Ok attempt ->
       out "connect" ("ok(" ^ attempt_str attempt ^ ")");
       print_status "status"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id);
       print_status "status_again"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "status_not_found_complete_no_submit";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"UC\",\"device_code\":\"dc\",\"interval\":1}";
  let env = make_env script in
  let exec = Oauth_exec.create env in
  print_status "status_missing"
    (exec.oauth_status ~integration_id:"github-copilot"
       ~attempt_id:"con_999999");
  (match
     exec.oauth_connect ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None ~label:None
   with
   | Ok attempt ->
       out "connect" ("ok(" ^ attempt_str attempt ^ ")");
       print_status "status_wrong_integration"
         (exec.oauth_status ~integration_id:"xai"
            ~attempt_id:attempt.attempt_id);
       print_unit_result "complete_no_submit"
         (exec.oauth_complete ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id ~code:"whatever");
       print_unit_result "complete_missing"
         (exec.oauth_complete ~integration_id:"github-copilot"
            ~attempt_id:"con_999999" ~code:"whatever")
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "expired_attempt";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"UC\",\"device_code\":\"dc\",\"interval\":1}";
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match
     exec.oauth_connect ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None ~label:None
   with
   | Ok attempt ->
       advance_now script 600000;
       print_status "status_expired"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id);
       print_status "status_after_expired"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "save_error_failed_outcome";
  let script = fresh_script () in
  script.save_queue := [ Error "disk full" ];
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"UC\",\"device_code\":\"dc\",\"interval\":1}";
  queue_http script 200 [] "{\"access_token\":\"cop-access\"}";
  queue_http script 200 [] "{\"chat_enabled\":true}";
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match
     exec.oauth_connect ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None ~label:None
   with
   | Ok attempt ->
       print_status "status_save_error"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id);
       print_status "status_again"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_http script 200 []
    "{\"verification_uri\":\"https://github.com/login/device\",\"user_code\":\"UC\",\"device_code\":\"dc\",\"interval\":1}";
  queue_http script 200 [] "{\"error\":\"access_denied\"}";
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match
     exec.oauth_connect ~integration_id:"github-copilot"
       ~method_id:"device" ~answer:None ~label:None
   with
   | Ok attempt ->
       print_status "status_failed"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id);
       print_status "status_failed_again"
         (exec.oauth_status ~integration_id:"github-copilot"
            ~attempt_id:attempt.attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "paste_complete_cancel";
  let script = fresh_script () in
  queue_random
    [
      "gitlab-state-0123456789abcdef";
      "gitlab-verifier-0123456789abcdefghijklmnopqr";
    ];
  queue_http script 200 []
    "{\"access_token\":\"gl-access\",\"refresh_token\":\"gl-refresh\",\"expires_in\":60}";
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match
     exec.oauth_connect ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None ~label:None
   with
   | Ok attempt ->
       out "connect" ("ok(" ^ attempt_str attempt ^ ")");
       let state = param_of_url attempt.url "state" in
       print_unit_result "complete"
         (exec.oauth_complete ~integration_id:"gitlab"
            ~attempt_id:attempt.attempt_id
            ~code:
              ("http://127.0.0.1:8080/callback?code=gl-code&state="
              ^ state));
       print_status "status"
         (exec.oauth_status ~integration_id:"gitlab"
            ~attempt_id:attempt.attempt_id);
       print_unit_result "complete_already"
         (exec.oauth_complete ~integration_id:"gitlab"
            ~attempt_id:attempt.attempt_id ~code:"whatever")
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  queue_random
    [
      "gitlab-state-0123456789abcdef";
      "gitlab-verifier-0123456789abcdefghijklmnopqr";
    ];
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match
     exec.oauth_connect ~integration_id:"gitlab" ~method_id:"pkce"
       ~answer:None ~label:None
   with
   | Ok attempt ->
       exec.oauth_cancel ~integration_id:"gitlab"
         ~attempt_id:attempt.attempt_id;
       print_status "status_after_cancel"
         (exec.oauth_status ~integration_id:"gitlab"
            ~attempt_id:attempt.attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "command_not_found";
  let script = fresh_script () in
  let env = make_env script in
  let exec = Oauth_exec.create env in
  print_command_connect "connect_none"
    (exec.command_connect ~integration_id:"custom" ~method_id:"cmd");
  script.command_of_table := [ ("custom", "cmd", Some []) ];
  print_command_connect "connect_empty"
    (exec.command_connect ~integration_id:"custom" ~method_id:"cmd");
  script.command_of_table := [ ("custom", "cmd", Some [ "" ]) ];
  print_command_connect "connect_empty_program"
    (exec.command_connect ~integration_id:"custom" ~method_id:"cmd");
  print_logs script;
  scenario "command_success";
  let script = fresh_script () in
  script.command_of_table :=
    [
      ( "custom",
        "cmd",
        Some [ "/bin/sh"; "-c"; "printf '  my-key\\n'" ] );
    ];
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match exec.command_connect ~integration_id:"custom" ~method_id:"cmd" with
   | Ok attempt ->
       print_command_connect "connect" (Ok attempt);
       let rec poll_final n =
         let status =
           exec.command_status ~integration_id:"custom"
             ~attempt_id:attempt.command_attempt_id
         in
         match status with
         | Ok (Auth_login.Command_pending _) when n < 200 ->
             Unix.sleepf 0.01;
             poll_final (n + 1)
         | _ -> print_command_status "status" status
       in
       poll_final 0
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "command_pending_cancel";
  let script = fresh_script () in
  script.command_of_table :=
    [
      ( "custom",
        "cmd",
        Some
          [
            "/bin/sh";
            "-c";
            "printf 'working...' >&2; sleep 5; printf 'key'";
          ] );
    ];
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match exec.command_connect ~integration_id:"custom" ~method_id:"cmd" with
   | Ok attempt ->
       let rec poll_pending n =
         let status =
           exec.command_status ~integration_id:"custom"
             ~attempt_id:attempt.command_attempt_id
         in
         match status with
         | Ok (Auth_login.Command_pending (Some _)) ->
             print_command_status "status_pending" status
         | Ok (Auth_login.Command_pending None) when n < 200 ->
             Unix.sleepf 0.01;
             poll_pending (n + 1)
         | _ -> print_command_status "status_pending" status
       in
       poll_pending 0;
       exec.command_cancel ~integration_id:"custom"
         ~attempt_id:attempt.command_attempt_id;
       print_command_status "status_after_cancel"
         (exec.command_status ~integration_id:"custom"
            ~attempt_id:attempt.command_attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  scenario "command_failures";
  let command_run label argv =
    let script = fresh_script () in
    script.command_of_table := [ ("custom", "cmd", Some argv) ];
    let env = make_env script in
    let exec = Oauth_exec.create env in
    (match
       exec.command_connect ~integration_id:"custom" ~method_id:"cmd"
     with
     | Ok attempt ->
         let rec poll_final n =
           let status =
             exec.command_status ~integration_id:"custom"
               ~attempt_id:attempt.command_attempt_id
           in
           match status with
           | Ok (Auth_login.Command_pending _) when n < 200 ->
               Unix.sleepf 0.01;
               poll_final (n + 1)
           | _ -> print_command_status label status
         in
         poll_final 0
     | Error message -> out "connect" ("error(" ^ q message ^ ")"));
    print_logs script
  in
  command_run "status_nonzero_stderr"
    [ "/bin/sh"; "-c"; "printf '  bad thing\\n' >&2; exit 3" ];
  command_run "status_nonzero_empty" [ "/bin/sh"; "-c"; "exit 3" ];
  command_run "status_empty_stdout" [ "/bin/sh"; "-c"; "printf '  \\n'" ];
  command_run "status_spawn_failure" [ "/nonexistent-xyz" ];
  scenario "command_save_error_expired_cancel_settled";
  let script = fresh_script () in
  script.save_queue := [ Error "disk full"; Error "disk full" ];
  script.command_of_table :=
    [ ("custom", "cmd", Some [ "/bin/sh"; "-c"; "printf 'my-key'" ]) ];
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match exec.command_connect ~integration_id:"custom" ~method_id:"cmd" with
   | Ok attempt ->
       let rec poll_final n =
         let status =
           exec.command_status ~integration_id:"custom"
             ~attempt_id:attempt.command_attempt_id
         in
         match status with
         | Ok (Auth_login.Command_pending _) when n < 200 ->
             Unix.sleepf 0.01;
             poll_final (n + 1)
         | _ -> print_command_status "status_save_error" status
       in
       poll_final 0;
       print_command_status "status_save_error_again"
         (exec.command_status ~integration_id:"custom"
            ~attempt_id:attempt.command_attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  script.command_of_table :=
    [
      ( "custom",
        "cmd",
        Some [ "/bin/sh"; "-c"; "sleep 5; printf 'key'" ] );
    ];
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match exec.command_connect ~integration_id:"custom" ~method_id:"cmd" with
   | Ok attempt ->
       advance_now script 600000;
       print_command_status "status_expired"
         (exec.command_status ~integration_id:"custom"
            ~attempt_id:attempt.command_attempt_id);
       print_command_status "status_after_expired"
         (exec.command_status ~integration_id:"custom"
            ~attempt_id:attempt.command_attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script;
  let script = fresh_script () in
  script.command_of_table :=
    [ ("custom", "cmd", Some [ "/bin/sh"; "-c"; "printf 'my-key'" ]) ];
  let env = make_env script in
  let exec = Oauth_exec.create env in
  (match exec.command_connect ~integration_id:"custom" ~method_id:"cmd" with
   | Ok attempt ->
       let rec poll_final n =
         let status =
           exec.command_status ~integration_id:"custom"
             ~attempt_id:attempt.command_attempt_id
         in
         match status with
         | Ok (Auth_login.Command_pending _) when n < 200 ->
             Unix.sleepf 0.01;
             poll_final (n + 1)
         | _ -> print_command_status "status" status
       in
       poll_final 0;
       exec.command_cancel ~integration_id:"custom"
         ~attempt_id:attempt.command_attempt_id;
       print_command_status "status_after_cancel_settled"
         (exec.command_status ~integration_id:"custom"
            ~attempt_id:attempt.command_attempt_id)
   | Error message -> out "connect" ("error(" ^ q message ^ ")"));
  print_logs script


(* --- refresh / revoke / resolve / remove / curl --- *)

let section_refresh () =
  section "refresh";
  scenario "refresh_dispatch_none";
  let script = fresh_script () in
  let env = make_env script in
  print_refresh "unknown_integration"
    (Oauth_exec.refresh_impl env ~integration_id:"custom"
       (oauth_cred "device" "r1" "a1" 0 None));
  print_refresh "key_cred"
    (Oauth_exec.refresh_impl env ~integration_id:"xai"
       (Credential.Key { key = "k1"; metadata = None }));
  print_refresh "wrong_method"
    (Oauth_exec.refresh_impl env ~integration_id:"xai"
       (oauth_cred "pkce" "r1" "a1" 0 None));
  print_refresh "poe_fresh"
    (Oauth_exec.refresh_impl env ~integration_id:"poe"
       (oauth_cred "browser" "r1" "a1" 2000000 None));
  print_refresh "poe_expired"
    (Oauth_exec.refresh_impl env ~integration_id:"poe"
       (oauth_cred "browser" "r1" "a1" 500000 None));
  script.getenv_table := [ ("SNOWFLAKE_CORTEX_TOKEN", "env-token") ];
  print_refresh "snowflake_env_token"
    (Oauth_exec.refresh_impl env ~integration_id:"snowflake-cortex"
       (oauth_cred "browser" "r1" "a1" 0
          (meta [ ("account", js "acct1") ])));
  print_logs script;
  scenario "refresh_xai";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"access_token\":\"a2\",\"refresh_token\":\"r2\",\"expires_in\":7200}";
  queue_http script 200 [] "{\"access_token\":\"a3\"}";
  queue_http script 400 [] "bad grant";
  queue_http script 200 [] "{\"refresh_token\":\"r4\"}";
  let env = make_env script in
  let cred = oauth_cred "device" "r1" "a1" 0 None in
  print_refresh "ok"
    (Oauth_exec.refresh_impl env ~integration_id:"xai" cred);
  print_refresh "keep_refresh"
    (Oauth_exec.refresh_impl env ~integration_id:"xai" cred);
  print_refresh "http_error"
    (Oauth_exec.refresh_impl env ~integration_id:"xai" cred);
  print_refresh "missing_access"
    (Oauth_exec.refresh_impl env ~integration_id:"xai" cred);
  print_logs script;
  scenario "refresh_gitlab";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"access_token\":\"ga2\",\"refresh_token\":\"gr2\",\"expires_in\":3600}";
  queue_http script 400 []
    "{\"error\":\"invalid_grant\",\"error_description\":\"token revoked\"}";
  let env = make_env script in
  let cred =
    oauth_cred "pkce" "gr1" "ga1" 0
      (meta
         [
           ("instanceUrl", js "https://gitlab.example.com");
           ("clientID", js "client-1234567890");
         ])
  in
  print_refresh "ok"
    (Oauth_exec.refresh_impl env ~integration_id:"gitlab" cred);
  print_refresh "cache_hit"
    (Oauth_exec.refresh_impl env ~integration_id:"gitlab" cred);
  let cred2 =
    oauth_cred "pkce" "gr-other" "ga1" 0
      (meta
         [
           ("instanceUrl", js "https://gitlab.example.com");
           ("clientID", js "client-1234567890");
         ])
  in
  print_refresh "invalid_grant"
    (Oauth_exec.refresh_impl env ~integration_id:"gitlab" cred2);
  print_logs script;
  scenario "refresh_console_chatgpt_litellm_legacy";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"access_token\":\"ca2\",\"refresh_token\":\"cr2\",\"expires_in\":3600,\"org_id\":\"org-9\"}";
  queue_http script 400 [] "{\"error\":\"invalid_grant\"}";
  queue_http script 200 []
    "{\"access_token\":\"ta2\",\"refresh_token\":\"tr2\",\"expires_in\":1800,\"scope\":\"openid profile\"}";
  queue_http script 400 [] "{\"error\":\"invalid_grant\"}";
  queue_http script 200 []
    "{\"access_token\":\"la2\",\"refresh_token\":\"lr2\",\"expires_in\":900,\"user_id\":\"u1\",\"team_id\":\"t1\"}";
  queue_http script 200 []
    "{\"access_token\":\"oa2\",\"refresh_token\":\"or2\",\"expires_in\":3600}";
  let env = make_env script in
  let console_cred =
    oauth_cred "device" "cr1" "ca1" 0
      (meta
         [
           ("server", js "https://console.example.com");
           ("orgID", js "org-1");
           ("orgName", js "Org One");
         ])
  in
  print_refresh "console_ok"
    (Oauth_exec.refresh_impl env ~integration_id:"opencode" console_cred);
  print_refresh "console_signed_out"
    (Oauth_exec.refresh_impl env ~integration_id:"opencode" console_cred);
  print_refresh "chatgpt_no_client"
    (Oauth_exec.refresh_impl env ~integration_id:"openai"
       (oauth_cred "chatgpt-token-sharing" "tr1" "ta1" 0 None));
  let chatgpt_cred =
    oauth_cred "chatgpt-token-sharing" "tr1" "ta1" 0
      (meta [ ("clientID", js "client-abc"); ("email", js "u@example.com") ])
  in
  print_refresh "chatgpt_ok"
    (Oauth_exec.refresh_impl env ~integration_id:"openai" chatgpt_cred);
  print_refresh "chatgpt_expired"
    (Oauth_exec.refresh_impl env ~integration_id:"openai" chatgpt_cred);
  print_refresh "litellm_missing_sign"
    (Oauth_exec.refresh_impl env ~integration_id:"litellm"
       (oauth_cred "browser" "lr1" "la1" 0 None));
  let litellm_cred =
    oauth_cred "browser" "lr1" "la1" 0
      (meta
         [
           ("clientID", js "lc1");
           ("tokenEndpoint", js "https://litellm.example.com/token");
           ("revocationEndpoint", js "https://litellm.example.com/revoke");
           ("resource", js "https://litellm.example.com");
           ("baseURL", js "https://litellm.example.com");
         ])
  in
  print_refresh "litellm_ok"
    (Oauth_exec.refresh_impl env ~integration_id:"litellm" litellm_cred);
  print_refresh "openai_legacy_ok"
    (Oauth_exec.refresh_impl env ~integration_id:"openai"
       (oauth_cred "chatgpt-browser" "or1" "oa1" 0
          (meta [ ("accountID", js "acct-1") ])));
  print_logs script;
  scenario "revoke_dispatch";
  let script = fresh_script () in
  queue_http script 200 [] "";
  queue_http script 500 [] "nope";
  queue_http script 200 [] "";
  queue_http script 200 [] "";
  queue_http script 400 [] "";
  queue_http script 200 [] "";
  queue_http script 200 [] "";
  let env = make_env script in
  print_revoke "unknown_integration"
    (Oauth_exec.revoke_impl env ~integration_id:"custom"
       (oauth_cred "device" "r1" "a1" 0 None));
  print_revoke "xai_ok"
    (Oauth_exec.revoke_impl env ~integration_id:"xai"
       (oauth_cred "device" "r1" "a1" 0 None));
  print_revoke "xai_fail"
    (Oauth_exec.revoke_impl env ~integration_id:"xai"
       (oauth_cred "browser" "r1" "a1" 0 None));
  print_revoke "gitlab_ok"
    (Oauth_exec.revoke_impl env ~integration_id:"gitlab"
       (oauth_cred "pkce" "gr1" "ga1" 0
          (meta [ ("instanceUrl", js "https://gitlab.example.com") ])));
  print_revoke "google_ok"
    (Oauth_exec.revoke_impl env ~integration_id:"google-ai-plan"
       (oauth_cred "google" "gr1" "ga1" 0 None));
  print_revoke "google_fail"
    (Oauth_exec.revoke_impl env ~integration_id:"google-ai-plan"
       (oauth_cred "google" "gr1" "ga1" 0 None));
  print_revoke "digitalocean_ok"
    (Oauth_exec.revoke_impl env ~integration_id:"digitalocean"
       (oauth_cred "browser" "dr1" "da1" 0 None));
  print_revoke "console_ok"
    (Oauth_exec.revoke_impl env ~integration_id:"opencode"
       (oauth_cred "device" "cr1" "ca1" 0
          (meta [ ("server", js "https://console.example.com") ])));
  print_revoke "litellm_no_sign"
    (Oauth_exec.revoke_impl env ~integration_id:"litellm"
       (oauth_cred "browser" "lr1" "la1" 0 None));
  print_revoke "chatgpt_no_client"
    (Oauth_exec.revoke_impl env ~integration_id:"openai"
       (oauth_cred "chatgpt-token-sharing" "tr1" "ta1" 0 None));
  print_logs script;
  scenario "resolve_credential";
  let script = fresh_script () in
  queue_http script 200 []
    "{\"access_token\":\"a2\",\"refresh_token\":\"r2\",\"expires_in\":7200}";
  queue_http script 400 [] "bad grant";
  let env = make_env script in
  let store = Credential.create_store () in
  add_entry store "id-key" "custom" "default" true
    (Credential.Key { key = "k1"; metadata = None });
  add_entry store "id-fresh" "xai" "default" true
    (oauth_cred "device" "rf" "af" 9000000 None);
  add_entry store "id-expiring" "xai" "work" false
    (oauth_cred "device" "r1" "a1" 1000000 None);
  add_entry store "id-unregistered" "github-copilot" "default" true
    (oauth_cred "device" "r9" "a9" 1000000 None);
  print_resolve "missing"
    (Oauth_exec.resolve_credential env store ~id:"id-nope" ());
  print_resolve "key"
    (Oauth_exec.resolve_credential env store ~id:"id-key" ());
  print_resolve "fresh"
    (Oauth_exec.resolve_credential env store ~id:"id-fresh" ());
  print_resolve "unregistered"
    (Oauth_exec.resolve_credential env store ~id:"id-unregistered" ());
  print_resolve "refreshed"
    (Oauth_exec.resolve_credential env store ~id:"id-expiring" ());
  out "store" (store_str store);
  add_entry store "id-expiring2" "xai" "other" false
    (oauth_cred "browser" "r3" "a3" 1000000 None);
  print_resolve "refresh_error"
    (Oauth_exec.resolve_credential env store ~id:"id-expiring2" ());
  out "store" (store_str store);
  print_logs script;
  scenario "remove_credential";
  let script = fresh_script () in
  queue_http script 200 [] "";
  let env = make_env script in
  let store = Credential.create_store () in
  add_entry store "id-a" "xai" "first" true
    (oauth_cred "device" "ra" "aa" 0 None);
  add_entry store "id-b" "xai" "second" false
    (oauth_cred "device" "rb" "ab" 0 None);
  add_entry store "id-key" "custom" "default" true
    (Credential.Key { key = "k1"; metadata = None });
  out_b "removed_active"
    (Oauth_exec.remove_credential env store ~id:"id-a");
  out "store" (store_str store);
  out_b "removed_missing"
    (Oauth_exec.remove_credential env store ~id:"id-nope");
  out_b "removed_key"
    (Oauth_exec.remove_credential env store ~id:"id-key");
  out "store" (store_str store);
  print_logs script;
  scenario "curl_transport";
  let script = fresh_script () in
  queue_curl 0
    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nX-Test:  spaced value \r\n\r\n{\"ok\":true}";
  queue_curl 0 "HTTP/1.1 204 No Content\r\n\r\n";
  queue_curl 0
    "HTTP/1.1 201 Created\r\nContent-Length: 5\r\n\r\nhello";
  queue_curl 0
    "HTTP/1.1 200 Connection established\r\n\r\nHTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\n\r\nmissing";
  queue_curl 7 "curl: (7) failed";
  queue_curl_error ();
  queue_curl 0
    "HTTP/1.1 abc Weird\r\nNoColonLine\r\nX-A:1\r\n: novalue\r\n\r\nbody-text";
  print_curl "get_ok"
    (Oauth_exec.curl_transport
       {
         Oauth_exec.meth = "GET";
         url = "https://api.example.com/items";
         headers = [ ("Accept", "application/json") ];
         body = "";
       });
  print_curl "post_empty"
    (Oauth_exec.curl_transport
       {
         Oauth_exec.meth = "POST";
         url = "https://api.example.com/items";
         headers = [];
         body = "";
       });
  print_curl "post_body"
    (Oauth_exec.curl_transport
       {
         Oauth_exec.meth = "post";
         url = "https://api.example.com/items";
         headers = [ ("Content-Type", "application/json") ];
         body = "{\"name\":\"x\"}";
       });
  print_curl "proxy_block"
    (Oauth_exec.curl_transport
       {
         Oauth_exec.meth = "GET";
         url = "https://api.example.com/missing";
         headers = [];
         body = "";
       });
  print_curl "exit_nonzero"
    (Oauth_exec.curl_transport
       {
         Oauth_exec.meth = "GET";
         url = "https://api.example.com/down";
         headers = [];
         body = "";
       });
  print_curl "engine_error"
    (Oauth_exec.curl_transport
       {
         Oauth_exec.meth = "DELETE";
         url = "https://api.example.com/items/1";
         headers = [];
         body = "";
       });
  print_curl "weird_status"
    (Oauth_exec.curl_transport
       {
         Oauth_exec.meth = "PUT";
         url = "https://api.example.com/items/2";
         headers = [];
         body = "payload";
       });
  print_logs script

let () =
  section_unit ();
  section_device ();
  section_codeflow ();
  section_browser ();
  section_gateway ();
  section_executor ();
  section_refresh ()
