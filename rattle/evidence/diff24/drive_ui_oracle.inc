(* Differential scenario: drive_ui (slice 24).
   Mirror of drive_ui_rattle.inc, same labels same order.
   Assumes p/pi/pb helpers and Drive_ui/Json/Websocket
   modules. Real loopback server (port 0) + socketpair
   serve_client scripts; writes printed as one hex blob,
   closed = EOF/reset observed before client close.
   Entry: drive_run. *)
let () = Sys.set_signal Sys.sigpipe Sys.Signal_ignore
let drive_log = ref []
let drive_note s = drive_log := s :: !drive_log
let drive_drain () =
  let r = List.rev !drive_log in drive_log := []; String.concat ";" r
let drive_cap_mode = ref 0
let drive_harness : Drive_ui.harness =
  { capture =
      (fun () ->
        drive_note "capture";
        match !drive_cap_mode with
        | 1 -> failwith "cap boom"
        | 2 -> raise (Unix.Unix_error (Unix.EIO, "read", ""))
        | _ -> Json.Object [ ("cap", Json.Number "1") ]);
    state =
      (fun () -> drive_note "state";
        Json.Object [ ("st", Json.String "idle") ]);
    snapshot =
      (fun () -> drive_note "snapshot"; Json.Array [ Json.String "row" ]);
    matches =
      (fun text -> drive_note ("matches:" ^ text); text = "hello");
    execute =
      (fun m params ->
        drive_note ("execute:" ^ m ^ ":" ^ Json.to_string params);
        if m = "ui.type" then Error "type exploded"
        else Ok (Json.Object [ ("did", Json.String m) ])) }
let drive_server =
  Drive_ui.start ~endpoint:"ws://127.0.0.1:0" ~version:"9.9" drive_harness
let drive_obj f = Json.Object f
let drive_s s = Json.String s
let drive_n s = Json.Number s
let drive_a xs = Json.Array xs
let drive_try_handle l m params =
  ignore (drive_drain ());
  (match (try Ok (Drive_ui.handle drive_server m params)
          with e -> Error (Printexc.to_string e)) with
   | Ok j -> p l ("ok:" ^ Json.to_string j)
   | Error e -> p l ("err:" ^ e));
  p (l ^ ".log") (drive_drain ())
let drive_dispatch l mode input =
  ignore (drive_drain ());
  let sent = ref [] in
  let send s =
    drive_note ("send:" ^ s);
    match mode with
    | "fail" -> failwith "send boom"
    | "fail-once" ->
        if !sent = [] then (sent := [ s ]; failwith "send boom")
        else sent := s :: !sent
    | "unix" -> raise (Unix.Unix_error (Unix.EPIPE, "write", ""))
    | _ -> sent := s :: !sent
  in
  (match (try Ok (Drive_ui.dispatch drive_server send input)
          with e -> Error (Printexc.to_string e)) with
   | Ok () -> p l "ok"
   | Error e -> p l ("err:" ^ e));
  p (l ^ ".sent") (String.concat "\n" (List.rev !sent));
  p (l ^ ".log") (drive_drain ())
let drive_frame ?(fin = true) opcode payload =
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
let drive_headers key =
  "GET / HTTP/1.1\r\nHost: x\r\nSec-WebSocket-Key: " ^ key ^ "\r\n\r\n"
let drive_pad_headers total =
  let prefix = "GET / HTTP/1.1\r\nSec-WebSocket-Key: kb\r\nX-Pad: " in
  prefix ^ String.make (total - String.length prefix) 'a'
let drive_read_avail fd =
  let buf = Buffer.create 4096 in
  let chunk = Bytes.create 4096 in
  let rec go () =
    match Unix.select [ fd ] [] [] 0.3 with
    | [], _, _ -> (Buffer.contents buf, false)
    | _ ->
        (match (try Ok (Unix.read fd chunk 0 4096)
                with Unix.Unix_error _ -> Error ()) with
         | Error () -> (Buffer.contents buf, true)
         | Ok 0 -> (Buffer.contents buf, true)
         | Ok n -> Buffer.add_subbytes buf chunk 0 n; go ())
  in
  go ()
let drive_serve l chunks =
  ignore (drive_drain ());
  let a, b = Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  let th = Thread.create (Drive_ui.serve_client drive_server) b in
  List.iter
    (fun c ->
      (try Drive_ui.write_all a c with _ -> ());
      Thread.delay 0.03)
    chunks;
  let out, eof = drive_read_avail a in
  p l out;
  pb (l ^ ".closed") eof;
  p (l ^ ".log") (drive_drain ());
  (try Unix.close a with _ -> ());
  Thread.join th

let drive_run () =
  p "capabilities" (String.concat "," Drive_ui.capabilities);
  pi "capabilities.n" (List.length Drive_ui.capabilities);

  drive_try_handle "hs.good" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1")])); ("requiredCapabilities", (drive_a [(drive_s "ui.type"); (drive_s "ui.capture")]))]);
  drive_try_handle "hs.no-params" "simulation.handshake" (drive_obj []);
  drive_try_handle "hs.params-arr" "simulation.handshake" (drive_a []);
  drive_try_handle "hs.params-null" "simulation.handshake" Json.Null;
  drive_try_handle "hs.role-other" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "agent")); ("offeredVersions", (drive_a [(drive_n "1")]))]);
  drive_try_handle "hs.role-empty" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "")); ("offeredVersions", (drive_a [(drive_n "1")]))]);
  drive_try_handle "hs.role-num" "simulation.handshake" (drive_obj [("expectedRole", (drive_n "1")); ("offeredVersions", (drive_a [(drive_n "1")]))]);
  drive_try_handle "hs.role-case" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "UI")); ("offeredVersions", (drive_a [(drive_n "1")]))]);
  drive_try_handle "hs.role-dup-bad-first" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "x")); ("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1")]))]);
  drive_try_handle "hs.role-dup-good-first" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("expectedRole", (drive_s "x")); ("offeredVersions", (drive_a [(drive_n "1")]))]);
  drive_try_handle "hs.ver-absent" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui"))]);
  drive_try_handle "hs.ver-null" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", Json.Null)]);
  drive_try_handle "hs.ver-1.0" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1.0")]))]);
  drive_try_handle "hs.ver-1e0" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1e0")]))]);
  drive_try_handle "hs.ver-01" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "01")]))]);
  drive_try_handle "hs.ver-str1" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_s "1")]))]);
  drive_try_handle "hs.ver-plus1" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "+1")]))]);
  drive_try_handle "hs.ver-nested" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_a [(drive_n "1")])]))]);
  drive_try_handle "hs.ver-second" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "2"); (drive_n "1")]))]);
  drive_try_handle "hs.ver-notarray" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_n "1"))]);
  drive_try_handle "hs.ver-empty" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a []))]);
  drive_try_handle "hs.req-nonstring" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1")])); ("requiredCapabilities", (drive_a [(drive_n "1"); Json.Bool true; Json.Null; (drive_a [])]))]);
  drive_try_handle "hs.req-unknown" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1")])); ("requiredCapabilities", (drive_a [(drive_s "ui.nope")]))]);
  drive_try_handle "hs.req-unknown-dup" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1")])); ("requiredCapabilities", (drive_a [(drive_s "x"); (drive_s "ui.type"); (drive_s "x"); (drive_s "y")]))]);
  drive_try_handle "hs.req-notarray" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1")])); ("requiredCapabilities", (drive_s "ui.type"))]);
  drive_try_handle "hs.req-semantic-known" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [(drive_n "1")])); ("requiredCapabilities", (drive_a [(drive_s "ui.click.semantic"); (drive_s "ui.recording.pointer")]))]);
  drive_try_handle "hs.order-role-first" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "x")); ("offeredVersions", (drive_a [])); ("requiredCapabilities", (drive_a [(drive_s "nope")]))]);
  drive_try_handle "hs.order-ver-before-caps" "simulation.handshake" (drive_obj [("expectedRole", (drive_s "ui")); ("offeredVersions", (drive_a [])); ("requiredCapabilities", (drive_a [(drive_s "nope")]))]);
  drive_try_handle "h.capture" "ui.capture" (drive_obj []);
  drive_try_handle "h.state" "ui.state" (drive_n "5");
  drive_try_handle "h.snapshot" "ui.snapshot" Json.Null;
  drive_try_handle "h.matches-hello" "ui.matches" (drive_obj [("text", (drive_s "hello"))]);
  drive_try_handle "h.matches-other" "ui.matches" (drive_obj [("text", (drive_s "bye"))]);
  drive_try_handle "h.matches-notext" "ui.matches" (drive_obj []);
  drive_try_handle "h.matches-textnum" "ui.matches" (drive_obj [("text", (drive_n "1"))]);
  drive_try_handle "h.matches-paramsarr" "ui.matches" (drive_a [(drive_s "hello")]);
  drive_try_handle "h.recording-finish" "ui.recording.finish" (drive_obj []);
  drive_try_handle "h.recording-pointer" "ui.recording.pointer" (drive_obj []);
  drive_try_handle "h.click-semantic" "ui.click.semantic" (drive_obj []);
  drive_try_handle "h.act.ui.type" "ui.type" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.act.ui.press" "ui.press" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.act.ui.enter" "ui.enter" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.act.ui.arrow" "ui.arrow" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.act.ui.focus" "ui.focus" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.act.ui.click" "ui.click" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.act.ui.mouse" "ui.mouse" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.act.ui.resize" "ui.resize" (drive_obj [("k", (drive_n "2"))]);
  drive_try_handle "h.unknown" "ui.nope" (drive_obj []);
  drive_try_handle "h.empty-method" "" (drive_obj []);
  drive_try_handle "h.case" "UI.CAPTURE" (drive_obj []);
  drive_cap_mode := 1;
  drive_try_handle "h.capture-fail" "ui.capture" (drive_obj []);
  drive_cap_mode := 2;
  drive_try_handle "h.capture-unix" "ui.capture" (drive_obj []);
  drive_cap_mode := 0;
  drive_dispatch "d.capture-id" "ok" "{\"id\":7,\"method\":\"ui.capture\"}";
  drive_dispatch "d.capture-noid" "ok" "{\"method\":\"ui.capture\"}";
  drive_dispatch "d.capture-idnull" "ok" "{\"id\":null,\"method\":\"ui.capture\"}";
  drive_dispatch "d.capture-idstr" "ok" "{\"id\":\"abc\",\"method\":\"ui.capture\"}";
  drive_dispatch "d.capture-idobj" "ok" "{\"id\":{\"x\":1},\"method\":\"ui.capture\"}";
  drive_dispatch "d.capture-idarr" "ok" "{\"id\":[1,\"a\"],\"method\":\"ui.capture\"}";
  drive_dispatch "d.capture-idnum-src" "ok" "{\"id\":1.50e2,\"method\":\"ui.capture\"}";
  drive_dispatch "d.unknown-id" "ok" "{\"id\":3,\"method\":\"ui.nope\"}";
  drive_dispatch "d.unknown-noid" "ok" "{\"method\":\"ui.nope\"}";
  drive_dispatch "d.parse-err" "ok" "{oops";
  drive_dispatch "d.parse-empty" "ok" "";
  drive_dispatch "d.request-arr" "ok" "[1,2]";
  drive_dispatch "d.request-num" "ok" "42";
  drive_dispatch "d.request-null" "ok" "null";
  drive_dispatch "d.request-str" "ok" "\"hi\"";
  drive_dispatch "d.method-num" "ok" "{\"id\":1,\"method\":5}";
  drive_dispatch "d.method-missing" "ok" "{\"id\":1}";
  drive_dispatch "d.params-missing-matches" "ok" "{\"id\":1,\"method\":\"ui.matches\"}";
  drive_dispatch "d.params-null-matches" "ok" "{\"id\":1,\"method\":\"ui.matches\",\"params\":null}";
  drive_dispatch "d.execute-err-id" "ok" "{\"id\":9,\"method\":\"ui.type\",\"params\":{\"text\":\"x\"}}";
  drive_dispatch "d.execute-err-noid" "ok" "{\"method\":\"ui.type\",\"params\":{}}";
  drive_dispatch "d.execute-ok-noid" "ok" "{\"method\":\"ui.press\",\"params\":{}}";
  drive_dispatch "d.handshake" "ok" "{\"id\":1,\"method\":\"simulation.handshake\",\"params\":{\"expectedRole\":\"ui\",\"offeredVersions\":[1],\"requiredCapabilities\":[\"ui.type\"]}}";
  drive_dispatch "d.handshake-ver10" "ok" "{\"id\":1,\"method\":\"simulation.handshake\",\"params\":{\"expectedRole\":\"ui\",\"offeredVersions\":[1.0]}}";
  drive_dispatch "d.dup-id-key" "ok" "{\"id\":1,\"id\":2,\"method\":\"ui.capture\"}";
  drive_dispatch "d.dup-method-key" "ok" "{\"id\":1,\"method\":\"ui.nope\",\"method\":\"ui.capture\"}";
  drive_dispatch "d.send-fail-always" "fail" "{\"id\":4,\"method\":\"ui.capture\"}";
  drive_dispatch "d.send-fail-once" "fail-once" "{\"id\":4,\"method\":\"ui.capture\"}";
  drive_dispatch "d.send-unix" "unix" "{\"id\":4,\"method\":\"ui.capture\"}";
  drive_dispatch "d.send-fail-noid-success" "fail" "{\"method\":\"ui.capture\"}";
  drive_dispatch "d.send-fail-parse-err" "fail" "{bad";
  drive_dispatch "d.send-unix-errframe" "unix" "{\"id\":4,\"method\":\"ui.nope\"}";
  drive_cap_mode := 1;
  drive_dispatch "d.capture-fail-id" "ok" "{\"id\":4,\"method\":\"ui.capture\"}";
  drive_dispatch "d.capture-fail-noid" "ok" "{\"method\":\"ui.capture\"}";
  drive_cap_mode := 2;
  drive_dispatch "d.capture-unix-id" "ok" "{\"id\":4,\"method\":\"ui.capture\"}";
  drive_cap_mode := 0;
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:8080")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.0" n
   | Error s -> p "ep.0" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:0")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.1" n
   | Error s -> p "ep.1" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:65535")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.2" n
   | Error s -> p "ep.2" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:65536")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.3" n
   | Error s -> p "ep.3" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:-1")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.4" n
   | Error s -> p "ep.4" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:+80")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.5" n
   | Error s -> p "ep.5" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:0x1F")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.6" n
   | Error s -> p "ep.6" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:0o17")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.7" n
   | Error s -> p "ep.7" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:0b101")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.8" n
   | Error s -> p "ep.8" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:1_000")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.9" n
   | Error s -> p "ep.9" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:_1")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.10" n
   | Error s -> p "ep.10" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:1_")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.11" n
   | Error s -> p "ep.11" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:1__0")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.12" n
   | Error s -> p "ep.12" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:+0x10")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.13" n
   | Error s -> p "ep.13" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:-0x10")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.14" n
   | Error s -> p "ep.14" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:080")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.15" n
   | Error s -> p "ep.15" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:80/path")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.16" n
   | Error s -> p "ep.16" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:80/")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.17" n
   | Error s -> p "ep.17" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:/path")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.18" n
   | Error s -> p "ep.18" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.19" n
   | Error s -> p "ep.19" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.20" n
   | Error s -> p "ep.20" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:80x")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.21" n
   | Error s -> p "ep.21" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1: 80")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.22" n
   | Error s -> p "ep.22" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:80 ")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.23" n
   | Error s -> p "ep.23" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:99999999999999999999999")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.24" n
   | Error s -> p "ep.24" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:4611686018427387903")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.25" n
   | Error s -> p "ep.25" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:4611686018427387904")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.26" n
   | Error s -> p "ep.26" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:-4611686018427387904")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.27" n
   | Error s -> p "ep.27" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://localhost:80")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.28" n
   | Error s -> p "ep.28" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "wss://127.0.0.1:80")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.29" n
   | Error s -> p "ep.29" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "WS://127.0.0.1:80")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.30" n
   | Error s -> p "ep.30" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.2:80")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.31" n
   | Error s -> p "ep.31" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:80?x")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.32" n
   | Error s -> p "ep.32" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.33" n
   | Error s -> p "ep.33" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "x")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.34" n
   | Error s -> p "ep.34" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:0X1f")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.35" n
   | Error s -> p "ep.35" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:0x_1f")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.36" n
   | Error s -> p "ep.36" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:0x1f_")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.37" n
   | Error s -> p "ep.37" ("err:" ^ s));
  (match (try Ok (Drive_ui.parse_endpoint "ws://127.0.0.1:-0")
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.38" n
   | Error s -> p "ep.38" ("err:" ^ s));
  (match Drive_ui.header_value ["Sec-WebSocket-Key: abc"] "sec-websocket-key" with
   | Some v -> p "hv.basic" ("S:" ^ v) | None -> p "hv.basic" "N");
  (match Drive_ui.header_value ["SEC-WEBSOCKET-KEY: abc"] "sec-websocket-key" with
   | Some v -> p "hv.case-name" ("S:" ^ v) | None -> p "hv.case-name" "N");
  (match Drive_ui.header_value ["sec-websocket-key: abc"] "SEC-WEBSOCKET-KEY" with
   | Some v -> p "hv.case-query" ("S:" ^ v) | None -> p "hv.case-query" "N");
  (match Drive_ui.header_value ["  X-Key \t : \t v v \r"] "x-key" with
   | Some v -> p "hv.trim" ("S:" ^ v) | None -> p "hv.trim" "N");
  (match Drive_ui.header_value ["X-Key: v"] " x-key " with
   | Some v -> p "hv.query-spaces" ("S:" ^ v) | None -> p "hv.query-spaces" "N");
  (match Drive_ui.header_value ["X: 1"; "X: 2"] "x" with
   | Some v -> p "hv.first-wins" ("S:" ^ v) | None -> p "hv.first-wins" "N");
  (match Drive_ui.header_value ["garbage"; "X: 2"] "x" with
   | Some v -> p "hv.no-colon-skip" ("S:" ^ v) | None -> p "hv.no-colon-skip" "N");
  (match Drive_ui.header_value ["X: a:b:c"] "x" with
   | Some v -> p "hv.colon-in-value" ("S:" ^ v) | None -> p "hv.colon-in-value" "N");
  (match Drive_ui.header_value ["X:"] "x" with
   | Some v -> p "hv.empty-value" ("S:" ^ v) | None -> p "hv.empty-value" "N");
  (match Drive_ui.header_value ["X:   "] "x" with
   | Some v -> p "hv.empty-value-spaces" ("S:" ^ v) | None -> p "hv.empty-value-spaces" "N");
  (match Drive_ui.header_value [": v"] "" with
   | Some v -> p "hv.empty-name" ("S:" ^ v) | None -> p "hv.empty-name" "N");
  (match Drive_ui.header_value [": v"] "x" with
   | Some v -> p "hv.empty-name-query-x" ("S:" ^ v) | None -> p "hv.empty-name-query-x" "N");
  (match Drive_ui.header_value ["Y: 1"] "x" with
   | Some v -> p "hv.absent" ("S:" ^ v) | None -> p "hv.absent" "N");
  (match Drive_ui.header_value [] "x" with
   | Some v -> p "hv.empty-headers" ("S:" ^ v) | None -> p "hv.empty-headers" "N");
  (match Drive_ui.header_value ["X: v\r"] "x" with
   | Some v -> p "hv.cr-line" ("S:" ^ v) | None -> p "hv.cr-line" "N");
  (match Drive_ui.header_value ["X:\x0bv\x0c"] "x" with
   | Some v -> p "hv.vtab-value" ("S:" ^ v) | None -> p "hv.vtab-value" "N");
  (match Drive_ui.header_value ["X Key: v"] "x key" with
   | Some v -> p "hv.name-inner-space" ("S:" ^ v) | None -> p "hv.name-inner-space" "N");
  (match Drive_ui.header_value ["X-\xc3\x84: v"] "x-\xc3\xa4" with
   | Some v -> p "hv.nonascii" ("S:" ^ v) | None -> p "hv.nonascii" "N");
  (match Drive_ui.string_field (drive_obj [ ("a", drive_s "v") ]) "a" with
   | Some v -> p "sf.ok" ("S:" ^ v) | None -> p "sf.ok" "N");
  (match Drive_ui.string_field (drive_obj [ ("a", drive_n "1") ]) "a" with
   | Some v -> p "sf.num" ("S:" ^ v) | None -> p "sf.num" "N");
  (match Drive_ui.string_field (drive_obj []) "a" with
   | Some v -> p "sf.absent" ("S:" ^ v) | None -> p "sf.absent" "N");
  (match Drive_ui.string_field (drive_a []) "a" with
   | Some v -> p "sf.nonobj" ("S:" ^ v) | None -> p "sf.nonobj" "N");
  drive_serve "sc.basic" [drive_headers "dGhlIHNhbXBsZSBub25jZQ=="; drive_frame 1 "{\"id\":1,\"method\":\"ui.capture\"}"];
  drive_serve "sc.leftover" [(drive_headers "key1" ^ drive_frame 1 "{\"id\":2,\"method\":\"ui.state\"}")];
  drive_serve "sc.headers-split" ["GET / HTTP/1.1\r"; "\nSec-WebSocket-Key: k2\r"; "\n\r"; "\n"; drive_frame 1 "{\"id\":3,\"method\":\"ui.snapshot\"}"];
  drive_serve "sc.missing-key" ["GET / HTTP/1.1\r\nHost: x\r\n\r\n"];
  drive_serve "sc.empty-key" [drive_headers ""];
  drive_serve "sc.key-case" ["GET / HTTP/1.1\r\nsec-websocket-key: k3\r\n\r\n"; drive_frame 9 "pingdata"];
  drive_serve "sc.ping" [drive_headers "k"; drive_frame 9 "abc"];
  drive_serve "sc.ping-nofin" [drive_headers "k"; drive_frame ~fin:false 9 "abc"];
  drive_serve "sc.ping-empty" [drive_headers "k"; drive_frame 9 ""];
  drive_serve "sc.close" [drive_headers "k"; drive_frame 8 "\x03\xe8"];
  drive_serve "sc.fragment" [drive_headers "k"; drive_frame ~fin:false 1 "{\"id\":5,\"method\":"; drive_frame ~fin:false 0 "\"ui.capture\""; drive_frame 0 "}"];
  drive_serve "sc.fragment-ping-between" [drive_headers "k"; drive_frame ~fin:false 1 "{\"id\":5,\"method\":"; drive_frame 9 "p"; drive_frame 0 "\"ui.capture\"}"];
  drive_serve "sc.binary" [drive_headers "k"; drive_frame 2 "{\"id\":6,\"method\":\"ui.state\"}"];
  drive_serve "sc.cont-alone" [drive_headers "k"; drive_frame 0 "{\"id\":7,\"method\":\"ui.state\"}"];
  drive_serve "sc.pong-ignored" [drive_headers "k"; drive_frame 10 "zz"; drive_frame 1 "{\"id\":8,\"method\":\"ui.state\"}"];
  drive_serve "sc.other-ignored" [drive_headers "k"; drive_frame 3 "zz"; drive_frame 1 "{\"id\":9,\"method\":\"ui.state\"}"];
  drive_serve "sc.other15-ignored" [drive_headers "k"; drive_frame 15 "zz"; drive_frame 1 "{\"id\":9,\"method\":\"ui.state\"}"];
  drive_serve "sc.unmasked" [drive_headers "k"; "\x81\x02hi"];
  drive_serve "sc.unmasked-leftover" [(drive_headers "k" ^ "\x81\x02hi")];
  drive_serve "sc.two-in-one" [drive_headers "k"; (drive_frame 1 "{\"id\":11,\"method\":\"ui.state\"}" ^ drive_frame 9 "p" ^ drive_frame 1 "{\"id\":12,\"method\":\"ui.capture\"}")];
  drive_serve "sc.close-then-more" [drive_headers "k"; (drive_frame 8 "" ^ drive_frame 1 "{\"id\":13,\"method\":\"ui.capture\"}")];
  drive_serve "sc.ping-then-close-same" [drive_headers "k"; (drive_frame 9 "p" ^ drive_frame 8 "")];
  drive_serve "sc.good-then-unmasked-same" [drive_headers "k"; (drive_frame 1 "{\"id\":14,\"method\":\"ui.state\"}" ^ "\x81\x02hi")];
  drive_serve "sc.noid-sideeffect" [drive_headers "k"; drive_frame 1 "{\"method\":\"ui.capture\"}"];
  drive_serve "sc.err-noid" [drive_headers "k"; drive_frame 1 "{\"method\":\"ui.nope\"}"];
  drive_serve "sc.parse-err-frame" [drive_headers "k"; drive_frame 1 "{bad"];
  drive_serve "sc.closed-mid-headers" ["GET / HTTP/1.1\r\n"];
  drive_serve "sc.closed-immediately" [];
  drive_serve "sc.headers-too-large" [String.make 70000 'a'];
  drive_serve "sc.headers-huge-with-term" [("GET / HTTP/1.1\r\nX-Pad: " ^ String.make 70000 'a' ^ "\r\nSec-WebSocket-Key: kbig\r\n\r\n")];
  drive_serve "sc.headers-exact-65536" [drive_pad_headers 65536; "\r\n\r\n"];
  drive_cap_mode := 1;
  drive_serve "sc.capture-fail" [drive_headers "k"; drive_frame 1 "{\"id\":20,\"method\":\"ui.capture\"}"; drive_frame 1 "{\"id\":21,\"method\":\"ui.state\"}"];
  drive_cap_mode := 0;
  drive_cap_mode := 2;
  drive_serve "sc.capture-unix" [drive_headers "k"; drive_frame 1 "{\"id\":22,\"method\":\"ui.capture\"}"; drive_frame 1 "{\"id\":23,\"method\":\"ui.state\"}"];
  drive_cap_mode := 0;
  drive_serve "sc.long-text-frame" [drive_headers "k"; (drive_frame 1 ("{\"id\":31,\"method\":\"ui.matches\",\"params\":{\"text\":\"" ^ String.make 200 'x' ^ "\"}}"))];
  (* write_all over socketpair *)
  let drive_wa, drive_wb =
    Unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Drive_ui.write_all drive_wa "hello world, drive";
  let drive_wbuf = Bytes.create 64 in
  let drive_wn = Unix.read drive_wb drive_wbuf 0 64 in
  p "writeall.data" (Bytes.sub_string drive_wbuf 0 drive_wn);
  Unix.close drive_wa; Unix.close drive_wb;
  (* start/stop: normalized where the port is ephemeral *)
  p "start.url-prefix" (String.sub (Drive_ui.url drive_server) 0 15);
  pb "start.port-nonzero"
    (Drive_ui.parse_endpoint (Drive_ui.url drive_server) > 0);
  List.iter
    (fun e ->
      match (try Ok (Drive_ui.start ~endpoint:e ~version:"v" drive_harness)
             with ex -> Error (Printexc.to_string ex)) with
      | Ok s -> p ("start." ^ e) (Drive_ui.url s); Drive_ui.stop s
      | Error s -> p ("start." ^ e) ("err:" ^ s))
    [ "ws://127.0.0.1:99999"; "ws://127.0.0.1:-1";
      "ws://127.0.0.1:abc"; "bad" ];
  let drive_s2 =
    Drive_ui.start ~endpoint:"ws://127.0.0.1:0" ~version:"v2" drive_harness in
  let drive_p2 = Drive_ui.parse_endpoint (Drive_ui.url drive_s2) in
  (match (try Ok (Drive_ui.start
                     ~endpoint:(Printf.sprintf "ws://127.0.0.1:%d" drive_p2)
                     ~version:"v" drive_harness)
          with ex -> Error (Printexc.to_string ex)) with
   | Ok s -> p "start.double-bind" ("ok:" ^ Drive_ui.url s); Drive_ui.stop s
   | Error s -> p "start.double-bind" ("err:" ^ s));
  (* loopback serve through the accept thread *)
  ignore (drive_drain ());
  let drive_fd = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.connect drive_fd (Unix.ADDR_INET (Unix.inet_addr_loopback, drive_p2));
  Drive_ui.write_all drive_fd
    (drive_headers "kloop"
     ^ drive_frame 1 "{\"id\":30,\"method\":\"ui.state\"}");
  let drive_out, _ = drive_read_avail drive_fd in
  p "serve-driver.writes" drive_out;
  Unix.close drive_fd;
  Thread.delay 0.1;
  Drive_ui.stop drive_s2;
  Drive_ui.stop drive_s2;
  p "start.stop-twice" "ok";
  p "serve-driver.log" (drive_drain ());
  Drive_ui.stop drive_server;
  p "done" "done"
