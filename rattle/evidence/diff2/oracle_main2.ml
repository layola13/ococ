(* Differential driver, slice 2: session_environment, network_guard,
   pty_protocol, unicode_norm. Same case table as src/main2.rt;
   outputs must match byte for byte. Byte strings print as hex. *)

let hex s =
  let b = Buffer.create (2 * String.length s) in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let opt_hex = function None -> "-" | Some s -> hex s

(* ---- session_environment ---- *)
let () =
  print_endline "== session_environment";
  let t = Session_environment.create () in
  let show id =
    match Session_environment.get t id with
    | None -> Printf.printf "get %s = -\n" (hex id)
    | Some vars ->
        Printf.printf "get %s = [%s]\n" (hex id)
          (String.concat ";"
             (List.map (fun (k, v) -> hex k ^ "=" ^ hex v) vars))
  in
  show "s1";
  Session_environment.set t "s1" [ ("A", "1"); ("B", "two") ];
  show "s1";
  Session_environment.set t "s2" [];
  show "s2";
  Session_environment.set t "s1" [ ("A", "overwritten") ];
  show "s1";
  show "s2";
  Session_environment.set t "" [ ("", "empty-id") ];
  show "";
  Session_environment.set t "caf\xc3\xa9" [ ("K\xc3\xa9", "v\xe2\x82\xac") ];
  show "caf\xc3\xa9";
  show "missing";
  Session_environment.clear t "s1";
  show "s1";
  Session_environment.clear t "s1";
  show "s1";
  Session_environment.clear t "never-existed";
  show "s2";
  show "";
  Session_environment.set t "s2" [ ("X", "y"); ("X", "z") ];
  show "s2"

(* ---- network_guard ---- *)
let urls =
  [
    "http://localhost/";
    "http://localhost:8080/path?q=1";
    "https://127.0.0.1/admin";
    "http://[::1]:3000/ws";
    "http://[::1]/";
    "http://example.com/";
    "https://sub.example.com:443/a/b";
    "http://LOCALHOST/";
    "http://Localhost/";
    "localhost:8080/path";
    "localhost";
    "127.0.0.1";
    "::1";
    "";
    "http://";
    "http:///path";
    "http:example.com";
    "http:/example.com";
    "http://user:pass@localhost:80/x";
    "http://a@b@example.com/";
    "http://@localhost/";
    "http://user@127.0.0.1@evil.com/";
    "http://[::2]/";
    "http://[::1";
    "http://[]/";
    "http://localhost./";
    "http://127.0.0.2/";
    "http://0.0.0.0/";
    "http://example.com?x=1";
    "http://localhost?x=1";
    "ftp://localhost/resource";
    "ws://[::1]:9";
    "http://caf\xc3\xa9.example/";
    "http://\xff\xfe/";
    "a://localhost";
    "://localhost";
    ":/localhost";
    "http://localhost:abc/";
    "http://:8080/";
    "@";
    "http://@@/";
    "HTTP://localhost/";
  ]

let () =
  print_endline "== network_guard hostname/loopback";
  List.iteri
    (fun i url ->
      Printf.printf "%d host=%s loop=%d\n" i
        (hex (Network_guard.hostname_of_url url))
        (if Network_guard.is_loopback_url url then 1 else 0))
    urls;
  print_endline "== network_guard refuse_network";
  let violations = ref [] in
  let fetch ~method_ url = Ok ("fetched:" ^ method_ ^ ":" ^ url) in
  let fetch_err ~method_:_ _url = Error "transport down" in
  let run label result =
    match result with
    | Ok body -> Printf.printf "%s ok=%s viol=%d\n" label (hex body) (List.length !violations)
    | Error msg ->
        Printf.printf "%s err=%s viol=%d\n" label (hex msg) (List.length !violations)
  in
  run "loopback-get"
    (Network_guard.refuse_network ~violations ~fetch ~method_:"GET"
       "http://localhost:1/x");
  run "remote-get"
    (Network_guard.refuse_network ~violations ~fetch ~method_:"GET"
       "https://example.com/x");
  run "remote-post"
    (Network_guard.refuse_network ~violations ~fetch ~method_:"POST"
       "https://api.example.com/v1");
  run "loopback-err"
    (Network_guard.refuse_network ~violations ~fetch:fetch_err ~method_:"GET"
       "http://127.0.0.1/");
  run "remote-empty-method"
    (Network_guard.refuse_network ~violations ~fetch ~method_:"" "http://evil.example/");
  List.iteri
    (fun i v -> Printf.printf "violation %d %s\n" i (hex v))
    !violations

(* ---- pty_protocol ---- *)
let () =
  print_endline "== pty_protocol meta_frame";
  List.iter
    (fun cursor ->
      Printf.printf "meta %d %s\n" cursor (hex (Pty_protocol.meta_frame cursor)))
    [ 0; 1; -1; 42; 123456789; 9007199254740991 ];
  print_endline "== pty_protocol chunks";
  let pattern n = String.init n (fun i -> Char.chr (i mod 251)) in
  List.iter
    (fun n ->
      let cs = Pty_protocol.chunks (pattern n) in
      let desc =
        List.map
          (fun c ->
            let sum =
              String.fold_left (fun acc ch -> acc + Char.code ch) 0 c
            in
            Printf.sprintf "%d:%d:%02x:%02x" (String.length c) sum
              (if String.length c = 0 then 0 else Char.code c.[0])
              (if String.length c = 0 then 0
               else Char.code c.[String.length c - 1]))
          cs
      in
      Printf.printf "chunks %d n=%d [%s] joined=%d\n" n (List.length cs)
        (String.concat "," desc)
        (String.length (String.concat "" cs)))
    [ 0; 1; 100; 65535; 65536; 65537; 131072; 200000 ];
  print_endline "== pty_protocol valid_utf8/decode_input";
  let cases =
    [
      "";
      "hello";
      "\x00\x01\x7f";
      "\xc3\xa9";
      "\xc2\x80";
      "\xdf\xbf";
      "\xe2\x82\xac";
      "\xe0\xa0\x80";
      "\xed\x9f\xbf";
      "\xee\x80\x80";
      "\xef\xbf\xbf";
      "\xf0\x90\x80\x80";
      "\xf0\x9f\x98\x80";
      "\xf4\x8f\xbf\xbf";
      "\x80";
      "\xbf\xbf";
      "\xc0\x80";
      "\xc1\xbf";
      "\xc2";
      "\xc2\x41";
      "\xe0\x80\x80";
      "\xe0\x9f\xbf";
      "\xed\xa0\x80";
      "\xed\xbf\xbf";
      "\xe2\x82";
      "\xe2\x28\xac";
      "\xf0\x80\x80\x80";
      "\xf0\x8f\xbf\xbf";
      "\xf4\x90\x80\x80";
      "\xf5\x80\x80\x80";
      "\xf8\x88\x80\x80\x80";
      "\xff";
      "ok\xc3\xa9bad\xff";
      "trailing\xe2\x82";
    ]
  in
  List.iteri
    (fun i s ->
      Printf.printf "%d valid=%d text=%s binary=%s\n" i
        (if Pty_protocol.valid_utf8 s then 1 else 0)
        (opt_hex (Pty_protocol.decode_input (Pty_protocol.Text s)))
        (opt_hex (Pty_protocol.decode_input (Pty_protocol.Binary s))))
    cases

(* ---- unicode_norm ---- *)
let cps_to_string cps = String.concat "," (List.map string_of_int cps)

let () =
  print_endline "== unicode_norm samples";
  let samples =
    [
      [];
      [ 97; 98; 99 ];
      [ 233 ];
      [ 201 ];
      [ 469 ];
      [ 482 ];
      [ 97; 768; 807 ];
      [ 97; 807; 768 ];
      [ 97; 768; 98; 807 ];
      [ 97; 776; 772; 807; 768 ];
      [ 44032 ];
      [ 0 ];
      [ -1 ];
      [ 1114111 ];
      [ 1114112 ];
      [ 768 ];
      [ 807; 768 ];
      [ 65; 778; 769 ];
      [ 506 ];
      [ 111; 795; 769 ];
    ]
  in
  List.iteri
    (fun i cps ->
      Printf.printf "%d [%s] -> [%s]\n" i (cps_to_string cps)
        (cps_to_string (Unicode_norm.decompose cps)))
    samples;
  List.iter
    (fun cp ->
      Printf.printf "class %d = %d\n" cp (Unicode_norm.combining_class cp))
    [ 0; 65; 768; 769; 772; 776; 807; 808; 795; -1; 1114111; 44032 ];
  print_endline "== unicode_norm exhaustive 0..70000";
  let count = ref 0 in
  for cp = 0 to 69999 do
    let d = Unicode_norm.decompose [ cp ] in
    let cls = Unicode_norm.combining_class cp in
    if d <> [ cp ] || cls <> 0 then begin
      incr count;
      Printf.printf "%d class=%d decomp=[%s]\n" cp cls (cps_to_string d)
    end
  done;
  Printf.printf "exhaustive_nontrivial=%d\n" !count
