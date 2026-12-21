(* Differential oracle for the proxy_flag crate. Runs the
   original lib/proxy_flag.ml + lib/json.ml +
   lib/global_paths.ml (extracted verbatim from git
   e5af7620 by the runner) against a Pty stub that is the
   real external (C stub calling libc unsetenv; the
   isatty override in the same C stub is driven by
   PXF_FAKE_TTY for the interactive arms, stdin is a
   piped line queue so tcgetattr fails as on the SLA
   side). Env mutation, files, fake sing-box scripts
   (listen/exit/sleep), a real listening socket and
   prompt stdin all run for real under $FIXDIR; the
   harness mirrors every row with the same scripts
   injected into PxfHost. Stderr is merged into stdout
   by the runner (driver flushes before module calls).
   All credential-shaped values are fake. *)

let fix = Sys.getenv "FIXDIR"
let port = int_of_string (Sys.getenv "PXF_PORT")
let port2 = int_of_string (Sys.getenv "PXF_PORT2")
let passwd_home = Sys.getenv "PXF_PASSWD_HOME"

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      let b = Char.code c in
      if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if b < 32 || b >= 127 then
        Buffer.add_string buf (Printf.sprintf "\\x%02x" b)
      else Buffer.add_char buf c)
    s;
  Buffer.contents buf

let replace_all s from into_ =
  let lf = String.length from in
  if lf = 0 then s
  else begin
    let buf = Buffer.create (String.length s) in
    let i = ref 0 in
    while !i < String.length s do
      if !i + lf <= String.length s
         && String.sub s !i lf = from then begin
        Buffer.add_string buf into_;
        i := !i + lf
      end else begin
        Buffer.add_char buf s.[!i];
        incr i
      end
    done;
    Buffer.contents buf
  end

let norm s = replace_all (replace_all s fix "FIX") passwd_home "PASSWD"

let line label value =
  Printf.printf "%s=%s\n" label (esc (norm value));
  flush stdout

let b v = if v then "1" else "0"
let opt_s = function Some s -> s | None -> "-"
let join sep items = String.concat sep items
let at rel = fix ^ "/" ^ rel

open Proxy_flag

let result_s = function Ok () -> "ok" | Error e -> "error:" ^ e

let str_result_s = function
  | Ok v -> "ok:" ^ v
  | Error e -> "error:" ^ e

let json_result_s = function
  | Ok v -> "ok:" ^ Json.to_string v
  | Error e -> "error:" ^ e

let proxy_names =
  [ "http_proxy"; "https_proxy"; "all_proxy"; "HTTP_PROXY";
    "HTTPS_PROXY"; "ALL_PROXY" ]

let env_s () =
  join "|" (List.map (fun n -> opt_s (Sys.getenv_opt n)) proxy_names)

let line_result_env label result =
  line label (result_s result ^ "|" ^ env_s ())

let set_env name = function
  | Some value -> Unix.putenv name value
  | None -> Pty.unsetenv name

let reset_env () =
  List.iter (fun n -> Pty.unsetenv n) proxy_names;
  set_env "SINGBOX_BIN" None;
  set_env "SINGBOX_CONFIG" None;
  set_env "OPENCODE_CONFIG_DIR" None;
  set_env "OPENCODE_TEST_HOME" None;
  set_env "PXF_FAKE_TTY" None;
  Unix.putenv "HOME" (at "home");
  Unix.putenv "XDG_CONFIG_HOME" (at "xdg-config");
  Unix.putenv "XDG_STATE_HOME" (at "xdg-state");
  Unix.putenv "XDG_DATA_HOME" (at "xdg-data");
  Unix.putenv "XDG_CACHE_HOME" (at "xdg-cache");
  Unix.putenv "PATH" (at "bin" ^ ":/usr/bin:/bin")

let write_file path content =
  Global_paths.mkdir_p (Filename.dirname path);
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let read_file_opt path =
  try
    let ic = open_in_bin path in
    let text =
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () -> In_channel.input_all ic)
    in
    Some text
  with _ -> None

let mode_s path =
  try
    Printf.sprintf "%03o"
      ((Unix.stat path).Unix.st_perm land 0o777)
  with _ -> "-"

let remove_if_exists path =
  try Unix.unlink path with _ -> ()

let argv_s config =
  let argv_file = config ^ ".argv" in
  let content =
    match read_file_opt argv_file with
    | Some text -> String.trim text
    | None -> ""
  in
  remove_if_exists argv_file;
  content

let kill_fake config =
  match read_file_opt (config ^ ".pid") with
  | Some text -> (
      remove_if_exists (config ^ ".pid");
      match int_of_string_opt (String.trim text) with
      | Some pid ->
          (try Unix.kill pid Sys.sigkill with _ -> ());
          (try ignore (Unix.waitpid [] pid) with _ -> ())
      | None -> ())
  | None -> ()

let listener = ref None

let open_listener () =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt sock Unix.SO_REUSEADDR true;
  Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
  Unix.listen sock 5;
  listener := Some sock

let close_listener () =
  match !listener with
  | Some sock ->
      listener := None;
      (try Unix.close sock with _ -> ())
  | None -> ()

let bytes_of_list xs =
  String.init (List.length xs) (fun i -> Char.chr (List.nth xs i))

(* ---------- pure rows ---------- *)

let pure_rows () =
  line "validate"
    (join "|"
       (List.map
          (fun v -> str_result_s (validate_explicit v))
          [ ""; "http://127.0.0.1:8080"; "https://proxy.example.com";
            "socks5://127.0.0.1:1080"; "socks5h://127.0.0.1:1080";
            "HTTP://127.0.0.1:8080"; "127.0.0.1:8080";
            "proxy.example.com:3128"; "user@proxy.example.com:8080";
            "proxy.example.com:0"; "proxy.example.com:99999";
            "ftp://proxy.example.com:21"; "http:foo";
            "http:///path"; "proxy.example.com:abc";
            "proxy.example.com"; "http://a b:8080";
            "http://a\tb:8080"; " :8080"; "[::1]:8080" ]));
  let extract_s args =
    match extract args with
    | Error e -> "error:" ^ e
    | Ok (rest, mode) ->
        join "," rest ^ "#"
        ^ (match mode with
           | None -> "-"
           | Some Auto -> "auto"
           | Some (Explicit v) -> "explicit:" ^ v)
  in
  line "extract_none" (extract_s [ "run"; "hi" ]);
  line "extract_url"
    (extract_s [ "--proxy"; "http://127.0.0.1:8080"; "run" ]);
  line "extract_bare" (extract_s [ "--proxy"; "run"; "hi" ]);
  line "extract_eq"
    (extract_s [ "run"; "--proxy=socks5://127.0.0.1:1080"; "hi" ]);
  line "extract_eq_empty" (extract_s [ "--proxy=" ]);
  line "extract_last_wins"
    (extract_s
       [ "--proxy"; "http://a.example.com:1"; "--proxy";
         "http://b.example.com:2" ]);
  line "extract_bare_then_url"
    (extract_s [ "--proxy"; "--proxy"; "http://a.example.com:1" ]);
  line "extract_separator"
    (extract_s [ "run"; "--"; "--proxy"; "http://a.example.com:1" ]);
  line "extract_at_end" (extract_s [ "run"; "--proxy" ]);
  line "extract_bare_hostport"
    (extract_s [ "--proxy"; "127.0.0.1:8080"; "run" ]);
  line "scheme_bare_looks"
    (join "|"
       (List.map
          (fun v ->
            opt_s (scheme_of v) ^ "/" ^ b (bare_host_port v) ^ "/"
            ^ b (looks_like_proxy_url v))
          [ "http://a"; "HTTP://a"; "a:b"; "a://b"; "://b";
            "host:8080"; "host:abc"; "host:"; ":8080"; "a/b:8080";
            "a b:8080"; "socks5h://a"; "ftp://a" ]));
  line "percent_decode"
    (join "|"
       (List.map percent_decode
          [ "a%20b%zz%2F"; "%41%42"; "%2"; "%"; "a+b"; "%c3%a9";
            "%FF%00x" ]));
  line "base64_decode"
    (join "|"
       (List.map
          (fun v -> opt_s (base64_decode v))
          [ "aGVsbG8gd29ybGQ="; "aGVsbG8gd29ybGQ"; "ZmFrZTpwYXNz";
            "Zm9v"; "Zm8="; "Zg=="; "Zg"; "Z"; "";
            "  Zm9v\nYmFy  "; "Zm9v!"; "-_8="; "+/8=";
            "Zm9v====" ]));
  let node_s raw =
    match parse_node_url raw with
    | None -> "-"
    | Some node ->
        join "|"
          [ node.userinfo; node.host; string_of_int node.port;
            join "&"
              (List.map (fun (k, v) -> k ^ "=" ^ v) node.query) ]
  in
  line "parse_node_url"
    (join ";"
       (List.map node_s
          [ "user:fake@host.example.com:443?security=tls&sni=a%20b#frag";
            "user@host.example.com:443/path?x=1";
            "user@[2001:db8::1]:8443";
            "user@[2001:db8::1]";
            "user@[2001:db8::1]:abc";
            "host.example.com:443";
            "user@:443";
            "user@host:0";
            "user@host:65536";
            "user@host:0x1F90";
            "user@host:+8080";
            "user@host:8_080";
            "us%40er%3Afake@ho%73t:443?a&b=&c=d%3De";
            "user@host:443?";
            "user@host:443?&&";
            "@host:443" ]));
  line "int_of_string"
    (join ","
       (List.map
          (fun s ->
            match int_of_string_opt s with
            | Some v -> string_of_int v
            | None -> "-")
          [ "0"; "+5"; "-5"; " 5"; "1_000"; "0x10"; "0x_1";
            "-0x10"; "4611686018427387903"; "4611686018427387904";
            "-4611686018427387904"; "-4611686018427387905";
            "0x7fffffffffffffff"; "0x4000000000000000"; ""; "0b101" ]))

let outbound_rows () =
  let row label node = line label (json_result_s (outbound_of_node node)) in
  row "outbound_empty" "";
  row "outbound_spaces" "   ";
  row "outbound_hello" "hello";
  row "outbound_ftp" "ftp://host.example.com:21";
  row "outbound_json_invalid" "{invalid";
  row "outbound_json_no_type" "{\"server\":\"127.0.0.1\"}";
  row "outbound_json_type_number" "{\"type\":123}";
  row "outbound_json_tag_forced"
    "{\"tag\":\"old\",\"type\":\"direct\",\"x\":1}";
  row "outbound_json_socks"
    "{\"type\":\"socks\",\"server\":\"127.0.0.1\",\"server_port\":1080}";
  row "outbound_vless_basic"
    "vless://11111111-2222-3333-4444-555555555555@vl.example.com:443#fake";
  row "outbound_vless_reality_ws"
    "vless://11111111-2222-3333-4444-555555555555@vl.example.com:443?security=reality&sni=s.example.com&pbk=fake-pbk&sid=abcd&fp=chrome&alpn=h2,http/1.1&type=ws&path=%2Fws&host=cdn.example.com&flow=xtls-rprx-vision&insecure=1";
  row "outbound_vless_none_grpc"
    "vless://uuid-fake@vl.example.com:443?security=none&type=grpc&serviceName=fake-svc";
  row "outbound_vless_httpupgrade"
    "vless://uuid-fake@vl.example.com:443?type=httpupgrade&host=h.example.com&path=/up";
  row "outbound_vless_http"
    "vless://uuid-fake@vl.example.com:443?security=tls&type=http&host=a.example.com,b.example.com&path=/h";
  row "outbound_vless_h2"
    "vless://uuid-fake@vl.example.com:443?type=h2";
  row "outbound_vless_unknown_transport"
    "vless://uuid-fake@vl.example.com:443?type=kcp";
  row "outbound_vless_raw_tls"
    "vless://uuid-fake@vl.example.com:443?type=raw&security=tls&insecure=true";
  row "outbound_vless_ipv6"
    "vless://uuid-fake@[2001:db8::1]:8443?security=tls";
  row "outbound_vless_userinfo_percent"
    "vless://user%40fake%3Apass@vl.example.com:443";
  row "outbound_vless_upper_scheme"
    "VLESS://uuid-fake@vl.example.com:443";
  row "outbound_vless_invalid" "vless://vl.example.com:443";
  row "outbound_vless_bad_port" "vless://uuid-fake@vl.example.com:0";
  row "outbound_trojan"
    "trojan://fake-trojan-pass@tr.example.com:443?sni=tr.example.com";
  row "outbound_trojan_none"
    "trojan://fake-trojan-pass@tr.example.com:443?security=none&type=ws&path=/t";
  row "outbound_trojan_invalid" "trojan://tr.example.com:443";
  row "outbound_hysteria2"
    "hysteria2://fake-hy-pass@hy.example.com:443?obfs=salamander&obfs-password=fake-obfs&sni=hy.example.com";
  row "outbound_hy2_none"
    "hy2://fake-hy-pass@hy.example.com:443?security=none";
  row "outbound_hy2_obfs_no_password"
    "hysteria2://fake-hy-pass@hy.example.com:443?obfs=salamander";
  row "outbound_hy2_invalid" "hysteria2://hy.example.com:443";
  row "outbound_ss_plain"
    "ss://aes-256-gcm:fake-ss-pass@ss.example.com:8388";
  row "outbound_ss_b64_userinfo"
    "ss://YWVzLTI1Ni1nY206ZmFrZS1zcy1wYXNz@ss.example.com:8388";
  row "outbound_ss_legacy"
    "ss://YWVzLTEyOC1nY206ZmFrZS1sZWdhY3ktcGFzc0Bzcy5leGFtcGxlLmNvbTo4Mzg4";
  row "outbound_ss_invalid" "ss://onlymethod@ss.example.com:8388";
  row "outbound_vmess"
    "vmess://eyJ2IjoiMiIsInBzIjoiZmFrZSIsImFkZCI6InZtZXNzLmV4YW1wbGUuY29tIiwicG9ydCI6IjQ0MyIsImlkIjoiMTExMTExMTEtMjIyMi0zMzMzLTQ0NDQtNTU1NTU1NTU1NTU1IiwiYWlkIjoiMCIsInNjeSI6ImF1dG8iLCJuZXQiOiJ3cyIsInR5cGUiOiJub25lIiwiaG9zdCI6ImNkbi5leGFtcGxlLmNvbSIsInBhdGgiOiIvd3MtcGF0aCIsInRscyI6InRscyIsInNuaSI6InNuaS5leGFtcGxlLmNvbSJ9";
  row "outbound_vmess_numeric"
    "vmess://eyJhZGQiOiJ2bTIuZXhhbXBsZS5jb20iLCJwb3J0Ijo4NDQzLCJpZCI6ImFhYWFhYWFhLWJiYmItY2NjYy1kZGRkLWVlZWVlZWVlZWVlZSIsImFpZCI6MiwibmV0IjoidGNwIn0=";
  row "outbound_vmess_invalid_b64" "vmess://!!!";
  row "outbound_vmess_not_json" "vmess://aGVsbG8=";
  row "outbound_vmess_missing_id"
    "vmess://eyJhZGQiOiJ4LmV4YW1wbGUuY29tIiwicG9ydCI6IjQ0MyJ9";
  (match
     outbound_of_node
       "vless://11111111-2222-3333-4444-555555555555@vl.example.com:443"
   with
   | Ok outbound ->
       line "config_pretty"
         (Json.to_string_pretty
            (config_of_outbound ~port:18080 outbound))
   | Error e -> line "config_pretty" ("error:" ^ e));
  let weird =
    "q\"bs\\nl\n" ^ bytes_of_list [ 255; 237; 160; 128; 1 ]
    ^ "\xc3\xa9"
  in
  line "pretty_weird"
    (Json.to_string_pretty
       (Json.Object
          [ ("k\"ey", Json.String weird);
            ("empty_arr", Json.Array []);
            ("empty_obj", Json.Object []);
            ("nested",
             Json.Array [ Json.Number "1.50"; Json.Bool true;
                          Json.Null ]) ]))

(* ---------- env / host rows ---------- *)

let env_rows () =
  reset_env ();
  List.iter
    (fun n -> Unix.putenv n "old-value")
    proxy_names;
  set_proxy_env "http://127.0.0.1:8080";
  line "env_set_http" (env_s ());
  List.iter
    (fun n -> Unix.putenv n "old-value")
    proxy_names;
  set_proxy_env "socks5h://127.0.0.1:1080";
  line "env_set_socks" (env_s ());
  set_proxy_env "ftp://127.0.0.1:21";
  line "env_set_unknown_scheme" (env_s ());
  reset_env ();
  line_result_env "apply_explicit_bare" (apply_explicit "127.0.0.1:8080");
  line_result_env "apply_explicit_invalid" (apply_explicit "ftp://127.0.0.1:21");
  line_result_env "apply_explicit_socks" (apply_explicit "socks5://127.0.0.1:1080");
  unset_all_proxy_env ();
  line "env_unset_all" (env_s ());
  reset_env ();
  Unix.putenv "https_proxy" "  ";
  Unix.putenv "http_proxy" " http://a.example.com:1 ";
  Unix.putenv "all_proxy" "socks5://b.example.com:2";
  line "system_value_http"
    (opt_s (system_proxy_value ()) ^ "|" ^ b (system_proxy_present ()));
  Unix.putenv "HTTPS_PROXY" "https://c.example.com:3";
  line "system_value_https_upper" (opt_s (system_proxy_value ()));
  Unix.putenv "https_proxy" "https://d.example.com:4";
  line "system_value_https_lower" (opt_s (system_proxy_value ()));
  reset_env ();
  Unix.putenv "ALL_PROXY" "socks5://b.example.com:2";
  line "system_value_all" (opt_s (system_proxy_value ()));
  reset_env ();
  line "system_value_none"
    (opt_s (system_proxy_value ()) ^ "|" ^ b (system_proxy_present ()));
  let hp v =
    match proxy_host_port v with
    | Some (host, p) -> host ^ ":" ^ string_of_int p
    | None -> "-"
  in
  line "proxy_host_port"
    (join "|"
       (List.map hp
          [ "http://user:fake@host.example.com:8080/path";
            "https://host.example.com";
            "socks5://host.example.com";
            "socks5h://host.example.com:9999";
            "host.example.com:1234";
            "host.example.com";
            "http://[::1]:8080";
            "http://[::1]";
            "http://[::1]:abc";
            "http://:8080";
            "";
            "http://host.example.com:0x1F90";
            "http://host.example.com:+8080";
            "http://host.example.com:8_080";
            "https://user@host.example.com" ]));
  open_listener ();
  line "port_listening"
    (b (port_listening port) ^ "|" ^ b (port_listening port2));
  line "tcp_connectable"
    (join "|"
       [ b (tcp_connectable "127.0.0.1" port);
         b (tcp_connectable "127.0.0.1" port2);
         b (tcp_connectable "localhost" port);
         b (tcp_connectable "256.256.256.256" port) ]);
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port);
  line "system_connectable_yes" (b (system_proxy_connectable ()));
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port2);
  line "system_connectable_no" (b (system_proxy_connectable ()));
  close_listener ();
  reset_env ();
  line "system_connectable_none" (b (system_proxy_connectable ()));
  let free = free_port () in
  line "free_port_props"
    (b
       (free > 1024
       && not (List.mem free [ 1080; 3128; 7890; 8080; 10808 ]))
    ^ "|" ^ b (port_listening free))

let discovery_rows () =
  reset_env ();
  Unix.putenv "SINGBOX_BIN" (at "bin/sing-box");
  line "find_singbox_env" (opt_s (find_sing_box ()));
  Unix.putenv "SINGBOX_BIN" (at "bin/nope");
  line "find_singbox_path" (opt_s (find_sing_box ()));
  Unix.putenv "SINGBOX_BIN" "";
  Unix.putenv "PATH" (at "altbin" ^ ":" ^ at "bin");
  line "find_singbox_path_second" (opt_s (find_sing_box ()));
  Unix.putenv "PATH" (":" ^ at "altbin");
  line "find_singbox_fallback" (opt_s (find_sing_box ()));
  set_env "PATH" None;
  line "find_singbox_no_path" (opt_s (find_sing_box ()));
  Unix.putenv "SINGBOX_BIN" (at "bin/sing-box-noexec");
  Unix.putenv "PATH" (at "altbin");
  line "find_singbox_noexec" (opt_s (find_sing_box ()));
  reset_env ();
  line "config_target_default" (config_target ());
  line "existing_default_absent" (opt_s (existing_config ()));
  write_file (config_target ()) "{}";
  line "existing_default_present" (opt_s (existing_config ()));
  remove_if_exists (config_target ());
  Unix.putenv "SINGBOX_CONFIG" (at "custom/my.json");
  line "config_target_env" (config_target ());
  line "existing_env_absent" (opt_s (existing_config ()));
  write_file (at "custom/my.json") "{}";
  line "existing_env_present" (opt_s (existing_config ()));
  Unix.putenv "SINGBOX_CONFIG" "";
  line "config_target_env_empty" (config_target ());
  reset_env ();
  Unix.putenv "OPENCODE_CONFIG_DIR" (at "occ-config");
  line "config_target_occ_dir" (config_target ());
  reset_env ();
  set_env "HOME" None;
  set_env "XDG_CONFIG_HOME" None;
  line "config_target_passwd" (config_target ());
  reset_env ();
  let port_row label content =
    let path = at ("portcfg/" ^ label ^ ".json") in
    (match content with
     | Some text -> write_file path text
     | None -> ());
    line ("port_of_config_" ^ label)
      (match port_of_config path with
       | Some p -> string_of_int p
       | None -> "-")
  in
  port_row "valid"
    (Some
       "{\"inbounds\":[{\"type\":\"mixed\",\"listen_port\":18080}]}");
  port_row "second"
    (Some
       "{\"inbounds\":[{\"type\":\"mixed\"},{\"listen_port\":18081}]}");
  port_row "float" (Some "{\"inbounds\":[{\"listen_port\":18080.0}]}");
  port_row "string"
    (Some "{\"inbounds\":[{\"listen_port\":\"18080\"}]}");
  port_row "fraction" (Some "{\"inbounds\":[{\"listen_port\":18080.5}]}");
  port_row "exp" (Some "{\"inbounds\":[{\"listen_port\":1e3}]}");
  port_row "negative" (Some "{\"inbounds\":[{\"listen_port\":-5}]}");
  port_row "huge" (Some "{\"inbounds\":[{\"listen_port\":1e20}]}");
  port_row "inbounds_object" (Some "{\"inbounds\":{}}");
  port_row "invalid" (Some "{nope");
  port_row "missing" None;
  Global_paths.mkdir_p (at "portcfg/dir.json");
  line "port_of_config_directory"
    (match port_of_config (at "portcfg/dir.json") with
     | Some p -> string_of_int p
     | None -> "-")

let write_config_rows () =
  reset_env ();
  let outbound =
    match
      outbound_of_node
        "vless://11111111-2222-3333-4444-555555555555@vl.example.com:443"
    with
    | Ok v -> v
    | Error _ -> Json.Null
  in
  let config = config_of_outbound ~port:18081 outbound in
  let path = at "wc/a/b/sing-box.json" in
  line "write_config_nested" (result_s (write_config path config));
  line "write_config_content" (opt_s (read_file_opt path));
  line "write_config_mode" (mode_s path);
  Unix.chmod path 0o644;
  write_file path "old";
  line "write_config_overwrite" (result_s (write_config path config));
  line "write_config_overwrite_mode" (mode_s path);
  write_file (at "wc-file") "x";
  line "write_config_parent_file"
    (result_s (write_config (at "wc-file/sing-box.json") config));
  Global_paths.mkdir_p (at "wc-dir");
  line "write_config_is_dir"
    (result_s (write_config (at "wc-dir") config))

let start_rows () =
  reset_env ();
  let log_path = at "xdg-state/opencode/sing-box.log" in
  remove_if_exists log_path;
  open_listener ();
  line_result_env "start_already_listening"
    (start_sing_box (at "bin/nope") (at "nope.json") port);
  line "start_already_listening_argv" (argv_s (at "nope.json"));
  line "start_already_listening_log"
    (b (Sys.file_exists log_path));
  close_listener ();
  reset_env ();
  let config1 = at "start1.json" in
  write_file config1
    (Printf.sprintf "{\"inbounds\":[{\"listen_port\":%d}]}" port);
  line_result_env "start_spawn_listen" (start_sing_box (at "bin/sing-box") config1 port);
  line "start_spawn_listen_argv" (argv_s config1);
  line "start_spawn_listen_log"
    (b (Sys.file_exists log_path) ^ "|" ^ mode_s log_path ^ "|"
    ^ opt_s (read_file_opt log_path));
  kill_fake config1;
  reset_env ();
  let config2 = at "start2.json" in
  write_file config2 "{}";
  line_result_env "start_spawn_exit" (start_sing_box (at "bin/sing-box-exit") config2 port2);
  line "start_spawn_exit_argv" (argv_s config2);
  kill_fake config2;
  reset_env ();
  let config3 = at "start3.json" in
  write_file config3 "{}";
  line_result_env "start_spawn_timeout" (start_sing_box (at "bin/sing-box-sleep") config3 port2);
  line "start_spawn_timeout_argv" (argv_s config3);
  kill_fake config3;
  reset_env ();
  let config4 = at "start4.json" in
  write_file config4 "{}";
  line_result_env "start_spawn_missing" (start_sing_box (at "bin/nope") config4 port2);
  line "start_spawn_missing_argv" (argv_s config4);
  reset_env ();
  write_file (at "blocker") "x";
  Unix.putenv "XDG_STATE_HOME" (at "blocker");
  line "start_log_blocked"
    (result_s (start_sing_box (at "bin/sing-box") config4 port2));
  reset_env ();
  flush stdout;
  print_install_guidance ();
  flush stderr;
  line "guidance_done" "1"

(* ---------- prompt rows (stdin queue) ---------- *)

let prompt_rows () =
  reset_env ();
  let options = [ ("1", "first"); ("2", "second") ] in
  let choice label =
    flush stdout;
    let value = prompt_choice ~default:"1" options in
    flush stderr;
    line label value
  in
  choice "prompt_choice_2";
  choice "prompt_choice_empty";
  choice "prompt_choice_invalid";
  choice "prompt_choice_trim";
  let node label =
    flush stdout;
    let value = prompt_node ~skip_label:"跳过" in
    flush stderr;
    line label (opt_s value)
  in
  node "prompt_node_line";
  node "prompt_node_empty"

(* ---------- flow rows ---------- *)

let flow_result label result =
  line label (result_s result ^ "|" ^ env_s ())

let custom_rows () =
  reset_env ();
  Unix.putenv "SINGBOX_CONFIG" (at "flow1/sing-box.json");
  Unix.putenv "https_proxy" "http://old.example.com:1";
  flush stdout;
  let r1 =
    custom_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
      ~on_skip:direct
  in
  flush stderr;
  flow_result "flow_custom_nontty" r1;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "SINGBOX_CONFIG" (at "flow2/sing-box.json");
  flush stdout;
  let r2 =
    custom_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
      ~on_skip:direct
  in
  flush stderr;
  let config2 = at "flow2/sing-box.json" in
  let actual_port =
    match port_of_config config2 with Some p -> p | None -> 0
  in
  let norm_port s =
    replace_all
      (replace_all s
         ("127.0.0.1:" ^ string_of_int actual_port)
         "127.0.0.1:PORT")
      ("\"listen_port\": " ^ string_of_int actual_port)
      "\"listen_port\": PORT"
  in
  line "flow_custom_node_valid"
    (norm_port (result_s r2 ^ "|" ^ env_s ()));
  line "flow_custom_node_valid_config"
    (norm_port (opt_s (read_file_opt config2)));
  line "flow_custom_node_valid_mode" (mode_s config2);
  line "flow_custom_node_valid_argv" (argv_s config2);
  kill_fake config2;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "SINGBOX_CONFIG" (at "flow3/sing-box.json");
  flush stdout;
  let r3 =
    custom_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
      ~on_skip:direct
  in
  flush stderr;
  flow_result "flow_custom_node_invalid" r3;
  line "flow_custom_node_invalid_config"
    (b (Sys.file_exists (at "flow3/sing-box.json")));
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  let config4 = at "flow4.json" in
  write_file config4
    (Printf.sprintf "{\"inbounds\":[{\"listen_port\":%d}]}" port);
  flush stdout;
  let r4 =
    custom_flow ~bin:(Some (at "bin/sing-box"))
      ~existing:(Some config4) ~on_skip:direct
  in
  flush stderr;
  flow_result "flow_custom_empty_existing" r4;
  line "flow_custom_empty_existing_argv" (argv_s config4);
  kill_fake config4;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  let config5 = at "flow5.json" in
  write_file config5 "{}";
  flush stdout;
  let r5 =
    custom_flow ~bin:(Some (at "bin/sing-box"))
      ~existing:(Some config5) ~on_skip:direct
  in
  flush stderr;
  flow_result "flow_custom_empty_no_port" r5;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "SINGBOX_CONFIG" (at "flow6/sing-box.json");
  Unix.putenv "https_proxy" "http://old.example.com:1";
  flush stdout;
  let r6 =
    custom_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
      ~on_skip:direct
  in
  flush stderr;
  flow_result "flow_custom_empty_skip" r6;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "SINGBOX_CONFIG" (at "flow7/sing-box.json");
  flush stdout;
  let r7 =
    custom_flow ~bin:None ~existing:None ~on_skip:direct
  in
  flush stderr;
  let config7 = at "flow7/sing-box.json" in
  let actual7 =
    match port_of_config config7 with Some p -> p | None -> 0
  in
  let norm7 s =
    replace_all s
      ("\"listen_port\": " ^ string_of_int actual7)
      "\"listen_port\": PORT"
  in
  flow_result "flow_custom_node_no_bin" r7;
  line "flow_custom_node_no_bin_config"
    (norm7 (opt_s (read_file_opt config7)))

let system_rows () =
  reset_env ();
  open_listener ();
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port);
  flush stdout;
  let r1 =
    system_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
  in
  flush stderr;
  flow_result "flow_system_connectable" r1;
  close_listener ();
  reset_env ();
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port2);
  flush stdout;
  let r2 =
    system_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
  in
  flush stderr;
  flow_result "flow_system_unreachable_nontty" r2;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port2);
  flush stdout;
  let r3 =
    system_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
  in
  flush stderr;
  flow_result "flow_system_choice_keep" r3;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port2);
  Unix.putenv "SINGBOX_CONFIG" (at "flow11/sing-box.json");
  flush stdout;
  let r4 =
    system_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
  in
  flush stderr;
  let config11 = at "flow11/sing-box.json" in
  let actual11 =
    match port_of_config config11 with Some p -> p | None -> 0
  in
  let norm11 s =
    replace_all
      (replace_all s
         ("127.0.0.1:" ^ string_of_int actual11)
         "127.0.0.1:PORT")
      ("\"listen_port\": " ^ string_of_int actual11)
      "\"listen_port\": PORT"
  in
  line "flow_system_choice_custom"
    (norm11 (result_s r4 ^ "|" ^ env_s ()));
  line "flow_system_choice_custom_config"
    (norm11 (opt_s (read_file_opt config11)));
  line "flow_system_choice_custom_argv" (argv_s config11);
  kill_fake config11;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port2);
  flush stdout;
  let r5 =
    system_flow ~bin:(Some (at "bin/sing-box")) ~existing:None
  in
  flush stderr;
  flow_result "flow_system_choice_default" r5

let auto_rows () =
  reset_env ();
  Unix.putenv "PATH" (at "altbin");
  Unix.putenv "SINGBOX_CONFIG" (at "flow13/sing-box.json");
  flush stdout;
  let r1 = apply Auto in
  flush stderr;
  flow_result "flow_auto_no_bin_nontty" r1;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port2);
  Unix.putenv "SINGBOX_CONFIG" (at "flow14/sing-box.json");
  flush stdout;
  let r2 = apply Auto in
  flush stderr;
  flow_result "flow_auto_system_custom_empty" r2;
  reset_env ();
  Unix.putenv "PXF_FAKE_TTY" "1";
  open_listener ();
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port);
  flush stdout;
  let r3 = apply Auto in
  flush stderr;
  flow_result "flow_auto_system_default" r3;
  close_listener ();
  reset_env ();
  let config16 = at "flow16.json" in
  write_file config16
    (Printf.sprintf "{\"inbounds\":[{\"listen_port\":%d}]}" port);
  Unix.putenv "SINGBOX_CONFIG" config16;
  flush stdout;
  let r4 = apply Auto in
  flush stderr;
  flow_result "flow_auto_existing" r4;
  line "flow_auto_existing_argv" (argv_s config16);
  kill_fake config16;
  reset_env ();
  let config17 = at "flow17.json" in
  write_file config17 "{}";
  Unix.putenv "SINGBOX_CONFIG" config17;
  flush stdout;
  let r5 = apply Auto in
  flush stderr;
  flow_result "flow_auto_existing_no_port" r5;
  reset_env ();
  flow_result "flow_apply_explicit"
    (apply (Explicit "socks5://127.0.0.1:1080"));
  reset_env ();
  open_listener ();
  Unix.putenv "https_proxy"
    ("http://127.0.0.1:" ^ string_of_int port);
  flush stdout;
  let r6 = apply Auto in
  flush stderr;
  flow_result "flow_apply_auto" r6;
  close_listener ()

let eof_rows () =
  reset_env ();
  flush stdout;
  let choice =
    prompt_choice ~default:"1" [ ("1", "first"); ("2", "second") ]
  in
  flush stderr;
  line "prompt_choice_eof" choice;
  flush stdout;
  let node = prompt_node ~skip_label:"跳过" in
  flush stderr;
  line "prompt_node_eof" (opt_s node);
  reset_env ();
  line "final_env" (env_s ())

let () =
  pure_rows ();
  outbound_rows ();
  env_rows ();
  discovery_rows ();
  write_config_rows ();
  start_rows ();
  prompt_rows ();
  custom_rows ();
  system_rows ();
  auto_rows ();
  eof_rows ();
  flush stdout
