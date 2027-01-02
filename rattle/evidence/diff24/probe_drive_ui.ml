(* Oracle probe: drive_ui semantics (slice 24).
   Compiled in a /tmp staging dir where drive_dep_*.ml are
   renamed to json.ml / project_id.ml (sha1_hex subset
   extract, lib/project_id.ml 7-74) / websocket.ml /
   drive_ui.ml verbatim. Real socketpair + loopback. *)
let () = Sys.set_signal Sys.sigpipe Sys.Signal_ignore
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b
let p l s = Printf.printf "%s %s\n%!" l (hex s)
let pi l i = Printf.printf "%s %d\n%!" l i
let pb l b = Printf.printf "%s %b\n%!" l b
let show_exn e = Printexc.to_string e

(* recording harness *)
let log = ref []
let note s = log := s :: !log
let drain () = let r = List.rev !log in log := []; String.concat ";" r
let cap_mode = ref "ok"
let harness : Drive_ui.harness =
  { capture =
      (fun () ->
        note "capture";
        match !cap_mode with
        | "fail" -> failwith "cap boom"
        | "unix" -> raise (Unix.Unix_error (Unix.EIO, "read", ""))
        | _ -> Json.Object [ ("cap", Json.Number "1") ]);
    state =
      (fun () -> note "state"; Json.Object [ ("st", Json.String "idle") ]);
    snapshot =
      (fun () -> note "snapshot"; Json.Array [ Json.String "row" ]);
    matches =
      (fun text -> note ("matches:" ^ text); text = "hello");
    execute =
      (fun m params ->
        note ("execute:" ^ m ^ ":" ^ Json.to_string params);
        if m = "ui.type" then Error "type exploded"
        else Ok (Json.Object [ ("did", Json.String m) ])) }

let server = Drive_ui.start ~endpoint:"ws://127.0.0.1:0" ~version:"9.9" harness
let () = p "url.shape" (String.sub (Drive_ui.url server) 0 15)
let () = pb "url.port-nonzero" (Drive_ui.parse_endpoint (Drive_ui.url server) > 0)

let try_handle l m params =
  ignore (drain ());
  (match (try Ok (Drive_ui.handle server m params)
          with e -> Error (show_exn e)) with
   | Ok j -> p l ("ok:" ^ Json.to_string j)
   | Error e -> p l ("err:" ^ e));
  p (l ^ ".log") (drain ())

let obj fields = Json.Object fields
let str s = Json.String s
let num s = Json.Number s
let arr xs = Json.Array xs
let hs fields = obj fields
let good_hs =
  hs [ ("expectedRole", str "ui");
       ("offeredVersions", arr [ num "1" ]);
       ("requiredCapabilities", arr [ str "ui.type"; str "ui.capture" ]) ]

let () =
  p "capabilities" (String.concat "," Drive_ui.capabilities);
  pi "capabilities.n" (List.length Drive_ui.capabilities);
  (* handshake branches *)
  try_handle "hs.good" "simulation.handshake" good_hs;
  try_handle "hs.no-params-obj" "simulation.handshake" (obj []);
  try_handle "hs.params-arr" "simulation.handshake" (arr []);
  try_handle "hs.params-null" "simulation.handshake" Json.Null;
  try_handle "hs.role-other" "simulation.handshake"
    (hs [ ("expectedRole", str "agent"); ("offeredVersions", arr [ num "1" ]) ]);
  try_handle "hs.role-empty" "simulation.handshake"
    (hs [ ("expectedRole", str ""); ("offeredVersions", arr [ num "1" ]) ]);
  try_handle "hs.role-num" "simulation.handshake"
    (hs [ ("expectedRole", num "1"); ("offeredVersions", arr [ num "1" ]) ]);
  try_handle "hs.role-case" "simulation.handshake"
    (hs [ ("expectedRole", str "UI"); ("offeredVersions", arr [ num "1" ]) ]);
  try_handle "hs.role-dup-first-bad" "simulation.handshake"
    (hs [ ("expectedRole", str "x"); ("expectedRole", str "ui");
          ("offeredVersions", arr [ num "1" ]) ]);
  try_handle "hs.role-dup-first-good" "simulation.handshake"
    (hs [ ("expectedRole", str "ui"); ("expectedRole", str "x");
          ("offeredVersions", arr [ num "1" ]) ]);
  let ver l v =
    try_handle l "simulation.handshake"
      (hs [ ("expectedRole", str "ui"); ("offeredVersions", v) ])
  in
  ver "hs.ver-missing" Json.Null;
  (* offeredVersions absent entirely *)
  try_handle "hs.ver-absent" "simulation.handshake"
    (hs [ ("expectedRole", str "ui") ]);
  ver "hs.ver-1.0" (arr [ num "1.0" ]);
  ver "hs.ver-1e0" (arr [ num "1e0" ]);
  ver "hs.ver-01" (arr [ num "01" ]);
  ver "hs.ver-str1" (arr [ str "1" ]);
  ver "hs.ver-plus1" (arr [ num "+1" ]);
  ver "hs.ver-nested" (arr [ arr [ num "1" ] ]);
  ver "hs.ver-second" (arr [ num "2"; num "1" ]);
  ver "hs.ver-notarray" (num "1");
  ver "hs.ver-empty" (arr []);
  let req l v =
    try_handle l "simulation.handshake"
      (hs [ ("expectedRole", str "ui"); ("offeredVersions", arr [ num "1" ]);
            ("requiredCapabilities", v) ])
  in
  req "hs.req-absent-ok" Json.Null;
  req "hs.req-nonstring-filtered" (arr [ num "1"; Json.Bool true; Json.Null; arr [] ]);
  req "hs.req-unknown" (arr [ str "ui.nope" ]);
  req "hs.req-unknown-dup" (arr [ str "x"; str "ui.type"; str "x"; str "y" ]);
  req "hs.req-notarray" (str "ui.type");
  req "hs.req-semantic-known" (arr [ str "ui.click.semantic"; str "ui.recording.pointer" ]);
  (* check order: role before version before caps *)
  try_handle "hs.order-role-first" "simulation.handshake"
    (hs [ ("expectedRole", str "x"); ("offeredVersions", arr []);
          ("requiredCapabilities", arr [ str "nope" ]) ]);
  try_handle "hs.order-ver-before-caps" "simulation.handshake"
    (hs [ ("expectedRole", str "ui"); ("offeredVersions", arr []);
          ("requiredCapabilities", arr [ str "nope" ]) ]);
  (* handle methods *)
  try_handle "h.capture" "ui.capture" (obj []);
  try_handle "h.state" "ui.state" (num "5");
  try_handle "h.snapshot" "ui.snapshot" Json.Null;
  try_handle "h.matches-hello" "ui.matches" (obj [ ("text", str "hello") ]);
  try_handle "h.matches-other" "ui.matches" (obj [ ("text", str "bye") ]);
  try_handle "h.matches-notext" "ui.matches" (obj []);
  try_handle "h.matches-textnum" "ui.matches" (obj [ ("text", num "1") ]);
  try_handle "h.matches-paramsarr" "ui.matches" (arr [ str "hello" ]);
  try_handle "h.recording-finish" "ui.recording.finish" (obj []);
  try_handle "h.recording-pointer" "ui.recording.pointer" (obj []);
  try_handle "h.click-semantic" "ui.click.semantic" (obj []);
  List.iter
    (fun m -> try_handle ("h.act." ^ m) m (obj [ ("k", num "2") ]))
    [ "ui.type"; "ui.press"; "ui.enter"; "ui.arrow"; "ui.focus";
      "ui.click"; "ui.mouse"; "ui.resize" ];
  try_handle "h.unknown" "ui.nope" (obj []);
  try_handle "h.empty-method" "" (obj []);
  try_handle "h.case" "UI.CAPTURE" (obj []);
  cap_mode := "fail";
  try_handle "h.capture-fail" "ui.capture" (obj []);
  cap_mode := "unix";
  try_handle "h.capture-unix" "ui.capture" (obj []);
  cap_mode := "ok"

(* dispatch *)
let dispatch_probe l ?(send_mode = "ok") input =
  ignore (drain ());
  let sent = ref [] in
  let send s =
    note ("send:" ^ s);
    match send_mode with
    | "fail" -> failwith "send boom"
    | "fail-once" ->
        if !sent = [] then (sent := [ s ]; failwith "send boom")
        else sent := s :: !sent
    | "unix" -> raise (Unix.Unix_error (Unix.EPIPE, "write", ""))
    | _ -> sent := s :: !sent
  in
  (match (try Ok (Drive_ui.dispatch server send input)
          with e -> Error (show_exn e)) with
   | Ok () -> p l "ok"
   | Error e -> p l ("err:" ^ e));
  p (l ^ ".sent") (String.concat "\n" (List.rev !sent));
  p (l ^ ".log") (drain ())

let () =
  dispatch_probe "d.capture-id"
    {|{"jsonrpc":"2.0","id":7,"method":"ui.capture"}|};
  dispatch_probe "d.capture-noid" {|{"method":"ui.capture"}|};
  dispatch_probe "d.capture-idnull" {|{"id":null,"method":"ui.capture"}|};
  dispatch_probe "d.capture-idstr" {|{"id":"abc","method":"ui.capture"}|};
  dispatch_probe "d.capture-idobj" {|{"id":{"x":1},"method":"ui.capture"}|};
  dispatch_probe "d.capture-idnum-src" {|{"id":1.50e2,"method":"ui.capture"}|};
  dispatch_probe "d.unknown-id" {|{"id":3,"method":"ui.nope"}|};
  dispatch_probe "d.unknown-noid" {|{"method":"ui.nope"}|};
  dispatch_probe "d.parse-err" {|{oops|};
  dispatch_probe "d.parse-empty" "";
  dispatch_probe "d.request-arr" {|[1,2]|};
  dispatch_probe "d.request-num" {|42|};
  dispatch_probe "d.request-null" {|null|};
  dispatch_probe "d.request-str" {|"hi"|};
  dispatch_probe "d.method-num" {|{"id":1,"method":5}|};
  dispatch_probe "d.method-missing" {|{"id":1}|};
  dispatch_probe "d.params-missing-matches" {|{"id":1,"method":"ui.matches"}|};
  dispatch_probe "d.params-null-matches"
    {|{"id":1,"method":"ui.matches","params":null}|};
  dispatch_probe "d.execute-err-id"
    {|{"id":9,"method":"ui.type","params":{"text":"x"}}|};
  dispatch_probe "d.execute-err-noid" {|{"method":"ui.type","params":{}}|};
  dispatch_probe "d.execute-ok-noid" {|{"method":"ui.press","params":{}}|};
  dispatch_probe "d.handshake"
    {|{"id":1,"method":"simulation.handshake","params":{"expectedRole":"ui","offeredVersions":[1],"requiredCapabilities":["ui.type"]}}|};
  dispatch_probe "d.handshake-ver10"
    {|{"id":1,"method":"simulation.handshake","params":{"expectedRole":"ui","offeredVersions":[1.0]}}|};
  dispatch_probe "d.dup-id-key" {|{"id":1,"id":2,"method":"ui.capture"}|};
  dispatch_probe "d.dup-method-key"
    {|{"id":1,"method":"ui.nope","method":"ui.capture"}|};
  cap_mode := "fail";
  dispatch_probe "d.capture-fail-id" {|{"id":4,"method":"ui.capture"}|};
  dispatch_probe "d.capture-fail-noid" {|{"method":"ui.capture"}|};
  cap_mode := "unix";
  dispatch_probe "d.capture-unix-id" {|{"id":4,"method":"ui.capture"}|};
  cap_mode := "ok";
  dispatch_probe "d.send-fail-always" ~send_mode:"fail"
    {|{"id":4,"method":"ui.capture"}|};
  dispatch_probe "d.send-fail-once" ~send_mode:"fail-once"
    {|{"id":4,"method":"ui.capture"}|};
  dispatch_probe "d.send-unix" ~send_mode:"unix"
    {|{"id":4,"method":"ui.capture"}|};
  dispatch_probe "d.send-fail-noid-success" ~send_mode:"fail"
    {|{"method":"ui.capture"}|};
  dispatch_probe "d.send-fail-parse-err" ~send_mode:"fail" {|{bad|}

(* parse_endpoint *)
let () =
  List.iter
    (fun e ->
      let l = "ep." ^ e in
      match (try Ok (Drive_ui.parse_endpoint e) with ex -> Error (show_exn ex)) with
      | Ok n -> pi l n
      | Error s -> p l ("err:" ^ s))
    [ "ws://127.0.0.1:8080"; "ws://127.0.0.1:0"; "ws://127.0.0.1:65535";
      "ws://127.0.0.1:65536"; "ws://127.0.0.1:-1"; "ws://127.0.0.1:+80";
      "ws://127.0.0.1:0x1F"; "ws://127.0.0.1:0o17"; "ws://127.0.0.1:0b101";
      "ws://127.0.0.1:1_000"; "ws://127.0.0.1:_1"; "ws://127.0.0.1:1_";
      "ws://127.0.0.1:1__0"; "ws://127.0.0.1:+0x10"; "ws://127.0.0.1:-0x10";
      "ws://127.0.0.1:080"; "ws://127.0.0.1:80/path"; "ws://127.0.0.1:80/";
      "ws://127.0.0.1:/path"; "ws://127.0.0.1:"; "ws://127.0.0.1";
      "ws://127.0.0.1:80x"; "ws://127.0.0.1: 80"; "ws://127.0.0.1:80 ";
      "ws://127.0.0.1:99999999999999999999999";
      "ws://127.0.0.1:4611686018427387903";
      "ws://127.0.0.1:4611686018427387904";
      "ws://localhost:80"; "wss://127.0.0.1:80"; "WS://127.0.0.1:80";
      "ws://127.0.0.2:80"; "ws://127.0.0.1:80?x"; ""; "x";
      "ws://127.0.0.1:0X1f"; "ws://127.0.0.1:0x_1f" ]

(* header_value *)
let () =
  let hv l headers name =
    match Drive_ui.header_value headers name with
    | Some v -> p l ("S:" ^ v)
    | None -> p l "N"
  in
  hv "hv.basic" [ "Sec-WebSocket-Key: abc" ] "sec-websocket-key";
  hv "hv.case-name" [ "SEC-WEBSOCKET-KEY: abc" ] "sec-websocket-key";
  hv "hv.case-query" [ "sec-websocket-key: abc" ] "SEC-WEBSOCKET-KEY";
  hv "hv.trim" [ "  X-Key \t : \t v v \r" ] "x-key";
  hv "hv.query-spaces" [ "X-Key: v" ] " x-key ";
  hv "hv.first-wins" [ "X: 1"; "X: 2" ] "x";
  hv "hv.no-colon-skip" [ "garbage"; "X: 2" ] "x";
  hv "hv.colon-in-value" [ "X: a:b:c" ] "x";
  hv "hv.empty-value" [ "X:" ] "x";
  hv "hv.empty-value-spaces" [ "X:   " ] "x";
  hv "hv.empty-name" [ ": v" ] "";
  hv "hv.empty-name-query-x" [ ": v" ] "x";
  hv "hv.absent" [ "Y: 1" ] "x";
  hv "hv.empty-headers" [] "x";
  hv "hv.cr-line" [ "X: v\r" ] "x";
  hv "hv.vtab-value" [ "X:\x0bv\x0c" ] "x";
  hv "hv.name-inner-space" [ "X Key: v" ] "x key";
  hv "hv.nonascii" [ "X-\xc3\x84: v" ] "x-\xc3\xa4"

(* string_field *)
let () =
  let sf l o n =
    match Drive_ui.string_field o n with
    | Some v -> p l ("S:" ^ v) | None -> p l "N"
  in
  sf "sf.ok" (obj [ ("a", str "v") ]) "a";
  sf "sf.num" (obj [ ("a", num "1") ]) "a";
  sf "sf.absent" (obj []) "a";
  sf "sf.nonobj" (arr []) "a";
  sf "sf.dup" (obj [ ("a", str "1"); ("a", str "2") ]) "a"

(* serve_client over socketpair *)
let masked_frame ?(fin = true) opcode payload =
  let mask = "\x01\x02\x03\x04" in
  let len = String.length payload in
  let b = Buffer.create (len + 14) in
  Buffer.add_char b (Char.chr ((if fin then 0x80 else 0) lor opcode));
  if len < 126 then Buffer.add_char b (Char.chr (0x80 lor len))
  else if len <= 0xffff then begin
    Buffer.add_char b (Char.chr (0x80 lor 126));
    Buffer.add_char b (Char.chr (len lsr 8));
    Buffer.add_char b (Char.chr (len land 0xff))
  end else begin
    Buffer.add_char b (Char.chr (0x80 lor 127));
    for i = 7 downto 0 do
      Buffer.add_char b (Char.chr ((len lsr (8 * i)) land 0xff))
    done
  end;
  Buffer.add_string b mask;
  String.iteri
    (fun i c ->
      Buffer.add_char b (Char.chr (Char.code c lxor Char.code mask.[i mod 4])))
    payload;
  Buffer.contents b

let read_avail fd timeout =
  let buf = Buffer.create 4096 in
  let chunk = Bytes.create 4096 in
  let rec go () =
    match Unix.select [ fd ] [] [] timeout with
    | [], _, _ -> (Buffer.contents buf, false)
    | _ ->
        (match (try Ok (Unix.read fd chunk 0 4096)
                with Unix.Unix_error _ -> Error ()) with
         | Error () -> (Buffer.contents buf, true)
         | Ok 0 -> (Buffer.contents buf, true)
         | Ok n -> Buffer.add_subbytes buf chunk 0 n; go ())
  in
  go ()

let serve_probe l chunks ?(close_after = true) () =
  ignore (drain ());
  let a, b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  let th = Thread.create (Drive_ui.serve_client server) b in
  List.iter
    (fun c ->
      (try Drive_ui.write_all a c with _ -> ());
      Thread.delay 0.02)
    chunks;
  let out, eof = read_avail a 0.4 in
  p l out;
  pb (l ^ ".eof") eof;
  p (l ^ ".log") (drain ());
  if close_after then (try Unix.close a with _ -> ());
  Thread.join th;
  if not close_after then (try Unix.close a with _ -> ())

let hs_headers key =
  "GET / HTTP/1.1\r\nHost: x\r\nSec-WebSocket-Key: " ^ key ^ "\r\n\r\n"
let rpc id m = Printf.sprintf {|{"id":%d,"method":"%s"}|} id m

let () =
  serve_probe "sc.basic"
    [ hs_headers "dGhlIHNhbXBsZSBub25jZQ==";
      masked_frame 1 (rpc 1 "ui.capture") ] ();
  serve_probe "sc.leftover"
    [ hs_headers "key1" ^ masked_frame 1 (rpc 2 "ui.state") ] ();
  serve_probe "sc.headers-split"
    [ "GET / HTTP/1.1\r"; "\nSec-WebSocket-Key: k2\r"; "\n\r"; "\n";
      masked_frame 1 (rpc 3 "ui.snapshot") ] ();
  serve_probe "sc.missing-key" [ "GET / HTTP/1.1\r\nHost: x\r\n\r\n" ] ();
  serve_probe "sc.empty-key" [ hs_headers "" ] ();
  serve_probe "sc.key-case"
    [ "GET / HTTP/1.1\r\nsec-websocket-key: k3\r\n\r\n";
      masked_frame 9 "pingdata" ] ();
  serve_probe "sc.ping" [ hs_headers "k"; masked_frame 9 "abc" ] ();
  serve_probe "sc.ping-nofin" [ hs_headers "k"; masked_frame ~fin:false 9 "abc" ] ();
  serve_probe "sc.close" [ hs_headers "k"; masked_frame 8 "\x03\xe8" ] ();
  serve_probe "sc.fragment"
    [ hs_headers "k";
      masked_frame ~fin:false 1 {|{"id":5,"method":|};
      masked_frame ~fin:false 0 {|"ui.capture"|};
      masked_frame 0 "}" ] ();
  serve_probe "sc.binary" [ hs_headers "k"; masked_frame 2 (rpc 6 "ui.state") ] ();
  serve_probe "sc.cont-alone" [ hs_headers "k"; masked_frame 0 (rpc 7 "ui.state") ] ();
  serve_probe "sc.pong-ignored"
    [ hs_headers "k"; masked_frame 10 "zz"; masked_frame 1 (rpc 8 "ui.state") ] ();
  serve_probe "sc.other-ignored"
    [ hs_headers "k"; masked_frame 3 "zz"; masked_frame 1 (rpc 9 "ui.state") ] ();
  serve_probe "sc.unmasked"
    [ hs_headers "k"; "\x81\x02hi" ] ();
  serve_probe "sc.unmasked-leftover" [ hs_headers "k" ^ "\x81\x02hi" ] ();
  serve_probe "sc.frame-split"
    [ hs_headers "k";
      String.sub (masked_frame 1 (rpc 10 "ui.capture")) 0 3;
      String.sub (masked_frame 1 (rpc 10 "ui.capture")) 3
        (String.length (masked_frame 1 (rpc 10 "ui.capture")) - 3) ] ();
  serve_probe "sc.two-in-one"
    [ hs_headers "k";
      masked_frame 1 (rpc 11 "ui.state") ^ masked_frame 9 "p"
      ^ masked_frame 1 (rpc 12 "ui.capture") ] ();
  serve_probe "sc.close-then-more"
    [ hs_headers "k";
      masked_frame 8 "" ^ masked_frame 1 (rpc 13 "ui.capture") ] ();
  serve_probe "sc.ping-then-close-same"
    [ hs_headers "k"; masked_frame 9 "p" ^ masked_frame 8 "" ] ();
  serve_probe "sc.noid-sideeffect"
    [ hs_headers "k"; masked_frame 1 {|{"method":"ui.capture"}|} ] ();
  serve_probe "sc.err-noid"
    [ hs_headers "k"; masked_frame 1 {|{"method":"ui.nope"}|} ] ();
  serve_probe "sc.parse-err-frame"
    [ hs_headers "k"; masked_frame 1 "{bad" ] ();
  (* closed during handshake: write partial then close *)
  serve_probe "sc.closed-mid-headers" [ "GET / HTTP/1.1\r\n" ] ();
  serve_probe "sc.closed-immediately" [] ();
  (* header too large: >65536 without terminator *)
  serve_probe "sc.headers-too-large"
    [ String.make 70000 'a' ] ();
  (* terminator beyond 65536 in one write: find wins *)
  serve_probe "sc.headers-huge-with-term"
    [ "GET / HTTP/1.1\r\nX-Pad: " ^ String.make 70000 'a'
      ^ "\r\nSec-WebSocket-Key: kbig\r\n\r\n" ] ();
  cap_mode := "fail";
  serve_probe "sc.capture-fail"
    [ hs_headers "k"; masked_frame 1 (rpc 20 "ui.capture");
      masked_frame 1 (rpc 21 "ui.state") ] ();
  cap_mode := "unix";
  serve_probe "sc.capture-unix"
    [ hs_headers "k"; masked_frame 1 (rpc 22 "ui.capture");
      masked_frame 1 (rpc 23 "ui.state") ] ();
  cap_mode := "ok"

(* start/stop real loopback *)
let () =
  let s2 = Drive_ui.start ~endpoint:"ws://127.0.0.1:0" ~version:"v2" harness in
  let port = Drive_ui.parse_endpoint (Drive_ui.url s2) in
  pi "start.port-pos" (if port > 0 then 1 else 0);
  let fd = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.connect fd (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
  Drive_ui.write_all fd (hs_headers "kloop" ^ masked_frame 1 (rpc 30 "ui.state"));
  let out, _ = read_avail fd 0.5 in
  p "start.loopback" out;
  Unix.close fd;
  Drive_ui.stop s2;
  Drive_ui.stop s2;
  p "start.stop-twice" "ok";
  Thread.delay 0.2;
  let fd2 = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  (match (try Unix.connect fd2 (Unix.ADDR_INET (Unix.inet_addr_loopback, port)); "connected"
          with e -> show_exn e) with
   | r -> p "start.connect-after-stop" r);
  (try Unix.close fd2 with _ -> ());
  List.iter
    (fun e ->
      match (try Ok (Drive_ui.start ~endpoint:e ~version:"v" harness)
             with ex -> Error (show_exn ex)) with
      | Ok s -> Drive_ui.stop s; p ("start." ^ e) "ok"
      | Error s -> p ("start." ^ e) ("err:" ^ s))
    [ "ws://127.0.0.1:65536"; "ws://127.0.0.1:-1"; "ws://127.0.0.1:99999";
      "ws://127.0.0.1:abc"; "bad" ];
  (* fixed port reuse after stop (SO_REUSEADDR) *)
  let s3 = Drive_ui.start ~endpoint:"ws://127.0.0.1:0" ~version:"v" harness in
  let p3 = Drive_ui.parse_endpoint (Drive_ui.url s3) in
  Drive_ui.stop s3;
  Thread.delay 0.1;
  (match (try Ok (Drive_ui.start
                     ~endpoint:(Printf.sprintf "ws://127.0.0.1:%d" p3)
                     ~version:"v" harness)
          with ex -> Error (show_exn ex)) with
   | Ok s -> p "start.rebind" (Drive_ui.url s); Drive_ui.stop s
   | Error s -> p "start.rebind" ("err:" ^ s));
  (* bind port truncates to 16 bits (Unix ADDR_INET):
     65536 -> 0 ephemeral, 99999 -> 34463, -1 -> 65535 *)
  List.iter
    (fun e ->
      match (try Ok (Drive_ui.start ~endpoint:e ~version:"v" harness)
             with ex -> Error (show_exn ex)) with
      | Ok s -> p ("start.url." ^ e) (Drive_ui.url s); Drive_ui.stop s
      | Error s -> p ("start.url." ^ e) ("err:" ^ s))
    [ "ws://127.0.0.1:99999"; "ws://127.0.0.1:-1" ];
  (* double bind same port: EADDRINUSE despite SO_REUSEADDR *)
  let s4 = Drive_ui.start ~endpoint:"ws://127.0.0.1:0" ~version:"v" harness in
  let p4 = Drive_ui.parse_endpoint (Drive_ui.url s4) in
  (match (try Ok (Drive_ui.start
                     ~endpoint:(Printf.sprintf "ws://127.0.0.1:%d" p4)
                     ~version:"v" harness)
          with ex -> Error (show_exn ex)) with
   | Ok s -> p "start.double-bind" ("ok:" ^ Drive_ui.url s); Drive_ui.stop s
   | Error s -> p "start.double-bind" ("err:" ^ s));
  Drive_ui.stop s4;
  Drive_ui.stop server;
  p "done" "done"
