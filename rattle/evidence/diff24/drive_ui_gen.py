#!/usr/bin/env python3
# Generate drive_ui_oracle.inc / drive_ui_rattle.inc from
# one shared scenario table (same labels, same order).
# Entry drive_run both sides. Head provides p/pi/pb
# (oracle p label string hex; rattle p label &[u8] hex).
# Oracle assumes Drive_ui/Json/Websocket modules; rattle
# assumes pub mod drive_ui/json/websocket/sha1.
import pathlib

here = pathlib.Path(__file__).resolve().parent

# ---- shared tables -------------------------------------------------
# Json exprs: (oracle, rattle) pairs via helpers below.
def O(fields):  # object from [(key, expr)]
    o = "(drive_obj [" + "; ".join(f'("{k}", {v[0]})' for k, v in fields) + "])"
    r = "drive_obj(vec![" + ", ".join(f'(b"{k}", {v[1]})' for k, v in fields) + "])"
    return (o, r)
def S(s): return (f'(drive_s "{s}")', f'drive_s(b"{s}")')
def N(s): return (f'(drive_n "{s}")', f'drive_n(b"{s}")')
def A(xs):
    return ("(drive_a [" + "; ".join(x[0] for x in xs) + "])",
            "drive_a(vec![" + ", ".join(x[1] for x in xs) + "])")
NULL = ("Json.Null", "crate::json::Json::Null")
TRUE = ("Json.Bool true", "crate::json::Json::Bool(true)")

def HS(role=None, ver=None, req=None):
    f = []
    if role is not None: f.append(("expectedRole", role))
    if ver is not None: f.append(("offeredVersions", ver))
    if req is not None: f.append(("requiredCapabilities", req))
    return O(f)

GOOD = HS(S("ui"), A([N("1")]), A([S("ui.type"), S("ui.capture")]))
handle_cases = [
    ("hs.good", "simulation.handshake", GOOD),
    ("hs.no-params", "simulation.handshake", O([])),
    ("hs.params-arr", "simulation.handshake", A([])),
    ("hs.params-null", "simulation.handshake", NULL),
    ("hs.role-other", "simulation.handshake", HS(S("agent"), A([N("1")]))),
    ("hs.role-empty", "simulation.handshake", HS(S(""), A([N("1")]))),
    ("hs.role-num", "simulation.handshake", HS(N("1"), A([N("1")]))),
    ("hs.role-case", "simulation.handshake", HS(S("UI"), A([N("1")]))),
    ("hs.role-dup-bad-first", "simulation.handshake",
     O([("expectedRole", S("x")), ("expectedRole", S("ui")),
        ("offeredVersions", A([N("1")]))])),
    ("hs.role-dup-good-first", "simulation.handshake",
     O([("expectedRole", S("ui")), ("expectedRole", S("x")),
        ("offeredVersions", A([N("1")]))])),
    ("hs.ver-absent", "simulation.handshake", HS(S("ui"))),
    ("hs.ver-null", "simulation.handshake", HS(S("ui"), NULL)),
    ("hs.ver-1.0", "simulation.handshake", HS(S("ui"), A([N("1.0")]))),
    ("hs.ver-1e0", "simulation.handshake", HS(S("ui"), A([N("1e0")]))),
    ("hs.ver-01", "simulation.handshake", HS(S("ui"), A([N("01")]))),
    ("hs.ver-str1", "simulation.handshake", HS(S("ui"), A([S("1")]))),
    ("hs.ver-plus1", "simulation.handshake", HS(S("ui"), A([N("+1")]))),
    ("hs.ver-nested", "simulation.handshake", HS(S("ui"), A([A([N("1")])]))),
    ("hs.ver-second", "simulation.handshake", HS(S("ui"), A([N("2"), N("1")]))),
    ("hs.ver-notarray", "simulation.handshake", HS(S("ui"), N("1"))),
    ("hs.ver-empty", "simulation.handshake", HS(S("ui"), A([]))),
    ("hs.req-nonstring", "simulation.handshake",
     HS(S("ui"), A([N("1")]), A([N("1"), TRUE, NULL, A([])]))),
    ("hs.req-unknown", "simulation.handshake",
     HS(S("ui"), A([N("1")]), A([S("ui.nope")]))),
    ("hs.req-unknown-dup", "simulation.handshake",
     HS(S("ui"), A([N("1")]),
        A([S("x"), S("ui.type"), S("x"), S("y")]))),
    ("hs.req-notarray", "simulation.handshake",
     HS(S("ui"), A([N("1")]), S("ui.type"))),
    ("hs.req-semantic-known", "simulation.handshake",
     HS(S("ui"), A([N("1")]),
        A([S("ui.click.semantic"), S("ui.recording.pointer")]))),
    ("hs.order-role-first", "simulation.handshake",
     HS(S("x"), A([]), A([S("nope")]))),
    ("hs.order-ver-before-caps", "simulation.handshake",
     HS(S("ui"), A([]), A([S("nope")]))),
    ("h.capture", "ui.capture", O([])),
    ("h.state", "ui.state", N("5")),
    ("h.snapshot", "ui.snapshot", NULL),
    ("h.matches-hello", "ui.matches", O([("text", S("hello"))])),
    ("h.matches-other", "ui.matches", O([("text", S("bye"))])),
    ("h.matches-notext", "ui.matches", O([])),
    ("h.matches-textnum", "ui.matches", O([("text", N("1"))])),
    ("h.matches-paramsarr", "ui.matches", A([S("hello")])),
    ("h.recording-finish", "ui.recording.finish", O([])),
    ("h.recording-pointer", "ui.recording.pointer", O([])),
    ("h.click-semantic", "ui.click.semantic", O([])),
] + [(f"h.act.{m}", m, O([("k", N("2"))]))
     for m in ["ui.type", "ui.press", "ui.enter", "ui.arrow",
               "ui.focus", "ui.click", "ui.mouse", "ui.resize"]] + [
    ("h.unknown", "ui.nope", O([])),
    ("h.empty-method", "", O([])),
    ("h.case", "UI.CAPTURE", O([])),
]

dispatch_cases = [  # (label, send_mode, input)
    ("d.capture-id", "ok", '{"id":7,"method":"ui.capture"}'),
    ("d.capture-noid", "ok", '{"method":"ui.capture"}'),
    ("d.capture-idnull", "ok", '{"id":null,"method":"ui.capture"}'),
    ("d.capture-idstr", "ok", '{"id":"abc","method":"ui.capture"}'),
    ("d.capture-idobj", "ok", '{"id":{"x":1},"method":"ui.capture"}'),
    ("d.capture-idarr", "ok", '{"id":[1,"a"],"method":"ui.capture"}'),
    ("d.capture-idnum-src", "ok", '{"id":1.50e2,"method":"ui.capture"}'),
    ("d.unknown-id", "ok", '{"id":3,"method":"ui.nope"}'),
    ("d.unknown-noid", "ok", '{"method":"ui.nope"}'),
    ("d.parse-err", "ok", "{oops"),
    ("d.parse-empty", "ok", ""),
    ("d.request-arr", "ok", "[1,2]"),
    ("d.request-num", "ok", "42"),
    ("d.request-null", "ok", "null"),
    ("d.request-str", "ok", '"hi"'),
    ("d.method-num", "ok", '{"id":1,"method":5}'),
    ("d.method-missing", "ok", '{"id":1}'),
    ("d.params-missing-matches", "ok", '{"id":1,"method":"ui.matches"}'),
    ("d.params-null-matches", "ok",
     '{"id":1,"method":"ui.matches","params":null}'),
    ("d.execute-err-id", "ok",
     '{"id":9,"method":"ui.type","params":{"text":"x"}}'),
    ("d.execute-err-noid", "ok", '{"method":"ui.type","params":{}}'),
    ("d.execute-ok-noid", "ok", '{"method":"ui.press","params":{}}'),
    ("d.handshake", "ok",
     '{"id":1,"method":"simulation.handshake","params":'
     '{"expectedRole":"ui","offeredVersions":[1],'
     '"requiredCapabilities":["ui.type"]}}'),
    ("d.handshake-ver10", "ok",
     '{"id":1,"method":"simulation.handshake","params":'
     '{"expectedRole":"ui","offeredVersions":[1.0]}}'),
    ("d.dup-id-key", "ok", '{"id":1,"id":2,"method":"ui.capture"}'),
    ("d.dup-method-key", "ok",
     '{"id":1,"method":"ui.nope","method":"ui.capture"}'),
    ("d.send-fail-always", "fail", '{"id":4,"method":"ui.capture"}'),
    ("d.send-fail-once", "fail-once", '{"id":4,"method":"ui.capture"}'),
    ("d.send-unix", "unix", '{"id":4,"method":"ui.capture"}'),
    ("d.send-fail-noid-success", "fail", '{"method":"ui.capture"}'),
    ("d.send-fail-parse-err", "fail", "{bad"),
    ("d.send-unix-errframe", "unix", '{"id":4,"method":"ui.nope"}'),
]

endpoints = [
    "ws://127.0.0.1:8080", "ws://127.0.0.1:0", "ws://127.0.0.1:65535",
    "ws://127.0.0.1:65536", "ws://127.0.0.1:-1", "ws://127.0.0.1:+80",
    "ws://127.0.0.1:0x1F", "ws://127.0.0.1:0o17", "ws://127.0.0.1:0b101",
    "ws://127.0.0.1:1_000", "ws://127.0.0.1:_1", "ws://127.0.0.1:1_",
    "ws://127.0.0.1:1__0", "ws://127.0.0.1:+0x10", "ws://127.0.0.1:-0x10",
    "ws://127.0.0.1:080", "ws://127.0.0.1:80/path", "ws://127.0.0.1:80/",
    "ws://127.0.0.1:/path", "ws://127.0.0.1:", "ws://127.0.0.1",
    "ws://127.0.0.1:80x", "ws://127.0.0.1: 80", "ws://127.0.0.1:80 ",
    "ws://127.0.0.1:99999999999999999999999",
    "ws://127.0.0.1:4611686018427387903",
    "ws://127.0.0.1:4611686018427387904",
    "ws://127.0.0.1:-4611686018427387904",
    "ws://localhost:80", "wss://127.0.0.1:80", "WS://127.0.0.1:80",
    "ws://127.0.0.2:80", "ws://127.0.0.1:80?x", "", "x",
    "ws://127.0.0.1:0X1f", "ws://127.0.0.1:0x_1f",
    "ws://127.0.0.1:0x1f_", "ws://127.0.0.1:-0",
]

header_cases = [  # (label, headers, name) raw bytes as latin-1 str
    ("hv.basic", ["Sec-WebSocket-Key: abc"], "sec-websocket-key"),
    ("hv.case-name", ["SEC-WEBSOCKET-KEY: abc"], "sec-websocket-key"),
    ("hv.case-query", ["sec-websocket-key: abc"], "SEC-WEBSOCKET-KEY"),
    ("hv.trim", ["  X-Key \t : \t v v \r"], "x-key"),
    ("hv.query-spaces", ["X-Key: v"], " x-key "),
    ("hv.first-wins", ["X: 1", "X: 2"], "x"),
    ("hv.no-colon-skip", ["garbage", "X: 2"], "x"),
    ("hv.colon-in-value", ["X: a:b:c"], "x"),
    ("hv.empty-value", ["X:"], "x"),
    ("hv.empty-value-spaces", ["X:   "], "x"),
    ("hv.empty-name", [": v"], ""),
    ("hv.empty-name-query-x", [": v"], "x"),
    ("hv.absent", ["Y: 1"], "x"),
    ("hv.empty-headers", [], "x"),
    ("hv.cr-line", ["X: v\r"], "x"),
    ("hv.vtab-value", ["X:\x0bv\x0c"], "x"),
    ("hv.name-inner-space", ["X Key: v"], "x key"),
    ("hv.nonascii", ["X-\xc3\x84: v"], "x-\xc3\xa4"),
]

# serve scenarios: chunk exprs (oracle, rattle)
def HDR(key): return (f'drive_headers "{key}"', f'drive_headers(b"{key}")')
def FR(op, payload):
    return (f'drive_frame {op} "{payload}"',
            f'drive_frame(true, {op}, b"{payload}")')
def FRF(op, payload):  # fin = false
    return (f'drive_frame ~fin:false {op} "{payload}"',
            f'drive_frame(false, {op}, b"{payload}")')
def CAT(*xs):
    return ("(" + " ^ ".join(x[0] for x in xs) + ")",
            "drive_cat(vec![" + ", ".join(x[1] for x in xs) + "])")
def RAW(o, r): return (o, r)
RPC = lambda i, m: '{\\"id\\":%d,\\"method\\":\\"%s\\"}' % (i, m)

serve_cases = [  # (label, [chunks], cap_mode)
    ("sc.basic", [HDR("dGhlIHNhbXBsZSBub25jZQ=="), FR(1, RPC(1, "ui.capture"))], 0),
    ("sc.leftover", [CAT(HDR("key1"), FR(1, RPC(2, "ui.state")))], 0),
    ("sc.headers-split",
     [RAW('"GET / HTTP/1.1\\r"', 'drive_v(b"GET / HTTP/1.1\\r")'),
      RAW('"\\nSec-WebSocket-Key: k2\\r"', 'drive_v(b"\\nSec-WebSocket-Key: k2\\r")'),
      RAW('"\\n\\r"', 'drive_v(b"\\n\\r")'),
      RAW('"\\n"', 'drive_v(b"\\n")'),
      FR(1, RPC(3, "ui.snapshot"))], 0),
    ("sc.missing-key",
     [RAW('"GET / HTTP/1.1\\r\\nHost: x\\r\\n\\r\\n"',
          'drive_v(b"GET / HTTP/1.1\\r\\nHost: x\\r\\n\\r\\n")')], 0),
    ("sc.empty-key", [HDR("")], 0),
    ("sc.key-case",
     [RAW('"GET / HTTP/1.1\\r\\nsec-websocket-key: k3\\r\\n\\r\\n"',
          'drive_v(b"GET / HTTP/1.1\\r\\nsec-websocket-key: k3\\r\\n\\r\\n")'),
      FR(9, "pingdata")], 0),
    ("sc.ping", [HDR("k"), FR(9, "abc")], 0),
    ("sc.ping-nofin", [HDR("k"), FRF(9, "abc")], 0),
    ("sc.ping-empty", [HDR("k"), FR(9, "")], 0),
    ("sc.close", [HDR("k"), FR(8, "\\x03\\xe8")], 0),
    ("sc.fragment",
     [HDR("k"), FRF(1, '{\\"id\\":5,\\"method\\":'),
      FRF(0, '\\"ui.capture\\"'), FR(0, "}")], 0),
    ("sc.fragment-ping-between",
     [HDR("k"), FRF(1, '{\\"id\\":5,\\"method\\":'),
      FR(9, "p"), FR(0, '\\"ui.capture\\"}')], 0),
    ("sc.binary", [HDR("k"), FR(2, RPC(6, "ui.state"))], 0),
    ("sc.cont-alone", [HDR("k"), FR(0, RPC(7, "ui.state"))], 0),
    ("sc.pong-ignored", [HDR("k"), FR(10, "zz"), FR(1, RPC(8, "ui.state"))], 0),
    ("sc.other-ignored", [HDR("k"), FR(3, "zz"), FR(1, RPC(9, "ui.state"))], 0),
    ("sc.other15-ignored", [HDR("k"), FR(15, "zz"), FR(1, RPC(9, "ui.state"))], 0),
    ("sc.unmasked",
     [HDR("k"), RAW('"\\x81\\x02hi"', 'drive_v(b"\\x81\\x02hi")')], 0),
    ("sc.unmasked-leftover",
     [CAT(HDR("k"), RAW('"\\x81\\x02hi"', 'drive_v(b"\\x81\\x02hi")'))], 0),
    ("sc.two-in-one",
     [HDR("k"), CAT(FR(1, RPC(11, "ui.state")), FR(9, "p"),
                    FR(1, RPC(12, "ui.capture")))], 0),
    ("sc.close-then-more",
     [HDR("k"), CAT(FR(8, ""), FR(1, RPC(13, "ui.capture")))], 0),
    ("sc.ping-then-close-same",
     [HDR("k"), CAT(FR(9, "p"), FR(8, ""))], 0),
    ("sc.good-then-unmasked-same",
     [HDR("k"), CAT(FR(1, RPC(14, "ui.state")),
                    RAW('"\\x81\\x02hi"', 'drive_v(b"\\x81\\x02hi")'))], 0),
    ("sc.noid-sideeffect",
     [HDR("k"), FR(1, '{\\"method\\":\\"ui.capture\\"}')], 0),
    ("sc.err-noid", [HDR("k"), FR(1, '{\\"method\\":\\"ui.nope\\"}')], 0),
    ("sc.parse-err-frame", [HDR("k"), FR(1, "{bad")], 0),
    ("sc.closed-mid-headers",
     [RAW('"GET / HTTP/1.1\\r\\n"', 'drive_v(b"GET / HTTP/1.1\\r\\n")')], 0),
    ("sc.closed-immediately", [], 0),
    ("sc.headers-too-large",
     [RAW("String.make 70000 'a'", "vec![b'a'; 70000]")], 0),
    ("sc.headers-huge-with-term",
     [RAW('("GET / HTTP/1.1\\r\\nX-Pad: " ^ String.make 70000 \'a\''
          ' ^ "\\r\\nSec-WebSocket-Key: kbig\\r\\n\\r\\n")',
          "drive_huge_headers()")], 0),
    ("sc.headers-exact-65536",
     [RAW("drive_pad_headers 65536", "drive_pad_headers(65536)"),
      RAW('"\\r\\n\\r\\n"', 'drive_v(b"\\r\\n\\r\\n")')], 0),
    # headers 65537+terminator is timing-fragile oracle-side
    # (coalesced read finds terminator before size check);
    # exact-65536 + too-large pin the boundary instead.
    ("sc.capture-fail",
     [HDR("k"), FR(1, RPC(20, "ui.capture")), FR(1, RPC(21, "ui.state"))], 1),
    ("sc.capture-unix",
     [HDR("k"), FR(1, RPC(22, "ui.capture")), FR(1, RPC(23, "ui.state"))], 2),
    ("sc.long-text-frame",
     [HDR("k"),
      RAW('(drive_frame 1 ("{\\"id\\":31,\\"method\\":\\"ui.matches\\",'
          '\\"params\\":{\\"text\\":\\"" ^ String.make 200 \'x\' ^ "\\"}}"))',
          "drive_frame(true, 1, &drive_long_rpc())")], 0),
]

# ---- oracle fragment ------------------------------------------------
oracle_head = '''(* Differential scenario: drive_ui (slice 24).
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
  p (l ^ ".sent") (String.concat "\\n" (List.rev !sent));
  p (l ^ ".log") (drive_drain ())
let drive_frame ?(fin = true) opcode payload =
  let mask = "\\x01\\x02\\x03\\x04" in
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
  "GET / HTTP/1.1\\r\\nHost: x\\r\\nSec-WebSocket-Key: " ^ key ^ "\\r\\n\\r\\n"
let drive_pad_headers total =
  let prefix = "GET / HTTP/1.1\\r\\nSec-WebSocket-Key: kb\\r\\nX-Pad: " in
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
'''

def ocaml_str(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') \
                  .replace('\n', '\\n').replace('\r', '\\r') \
                  .replace('\t', '\\t') + '"'

def ocaml_bytes_str(s):
    out = '"'
    for ch in s:
        o = ord(ch)
        if ch == '"': out += '\\"'
        elif ch == '\\': out += '\\\\'
        elif ch == '\n': out += '\\n'
        elif ch == '\r': out += '\\r'
        elif ch == '\t': out += '\\t'
        elif 32 <= o < 127: out += ch
        else: out += '\\x%02x' % o
    return out + '"'

o = [oracle_head]
for label, method, params in handle_cases:
    o.append(f'  drive_try_handle "{label}" {ocaml_str(method)} {params[0]};')
o.append('  drive_cap_mode := 1;')
o.append('  drive_try_handle "h.capture-fail" "ui.capture" (drive_obj []);')
o.append('  drive_cap_mode := 2;')
o.append('  drive_try_handle "h.capture-unix" "ui.capture" (drive_obj []);')
o.append('  drive_cap_mode := 0;')
for label, mode, inp in dispatch_cases:
    o.append(f'  drive_dispatch "{label}" "{mode}" {ocaml_str(inp)};')
o.append('  drive_cap_mode := 1;')
o.append('  drive_dispatch "d.capture-fail-id" "ok" '
         + ocaml_str('{"id":4,"method":"ui.capture"}') + ';')
o.append('  drive_dispatch "d.capture-fail-noid" "ok" '
         + ocaml_str('{"method":"ui.capture"}') + ';')
o.append('  drive_cap_mode := 2;')
o.append('  drive_dispatch "d.capture-unix-id" "ok" '
         + ocaml_str('{"id":4,"method":"ui.capture"}') + ';')
o.append('  drive_cap_mode := 0;')
for i, e in enumerate(endpoints):
    o.append(f'''  (match (try Ok (Drive_ui.parse_endpoint {ocaml_str(e)})
          with ex -> Error (Printexc.to_string ex)) with
   | Ok n -> pi "ep.{i}" n
   | Error s -> p "ep.{i}" ("err:" ^ s));''')
for label, headers, name in header_cases:
    hs = "[" + "; ".join(ocaml_bytes_str(h) for h in headers) + "]"
    o.append(f'''  (match Drive_ui.header_value {hs} {ocaml_bytes_str(name)} with
   | Some v -> p "{label}" ("S:" ^ v) | None -> p "{label}" "N");''')
o.append('''  (match Drive_ui.string_field (drive_obj [ ("a", drive_s "v") ]) "a" with
   | Some v -> p "sf.ok" ("S:" ^ v) | None -> p "sf.ok" "N");
  (match Drive_ui.string_field (drive_obj [ ("a", drive_n "1") ]) "a" with
   | Some v -> p "sf.num" ("S:" ^ v) | None -> p "sf.num" "N");
  (match Drive_ui.string_field (drive_obj []) "a" with
   | Some v -> p "sf.absent" ("S:" ^ v) | None -> p "sf.absent" "N");
  (match Drive_ui.string_field (drive_a []) "a" with
   | Some v -> p "sf.nonobj" ("S:" ^ v) | None -> p "sf.nonobj" "N");''')
for label, chunks, mode in serve_cases:
    if mode:
        o.append(f'  drive_cap_mode := {mode};')
    cs = "[" + "; ".join(c[0] for c in chunks) + "]"
    o.append(f'  drive_serve "{label}" {cs};')
    if mode:
        o.append('  drive_cap_mode := 0;')
o.append('''  (* write_all over socketpair *)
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
     ^ drive_frame 1 "{\\"id\\":30,\\"method\\":\\"ui.state\\"}");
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
''')
(here / "drive_ui_oracle.inc").write_text("\n".join(o))

# ---- rattle fragment --------------------------------------------------
rattle_head = '''// Differential scenario: drive_ui (slice 24).
// Mirror of drive_ui_oracle.inc, same labels same order.
// Assumes pub mod drive_ui/json/websocket/sha1 and
// p/pi/pb helpers (p label &[u8] prints hex). Fake host
// mirrors the oracle socket layer: listen truncates the
// port to 16 bits (0 -> ephemeral 4242), double bind of
// a bound truncated port is EADDRINUSE, serve scripts
// feed the Client step machine in <=4096 chunks (the
// oracle read cap). Entry: drive_run.

use std::cell::{Cell, RefCell};
use std::rc::Rc;

fn drive_v(drive_s: &[u8]) -> Vec<u8> {
    Vec::from(drive_s)
}

fn drive_cat(drive_parts: Vec<Vec<u8>>) -> Vec<u8> {
    let mut drive_out = Vec::new();
    for drive_part in &drive_parts {
        drive_out.extend_from_slice(drive_part);
    }
    drive_out
}

fn drive_obj(
    drive_fields: Vec<(&[u8], crate::json::Json)>,
) -> crate::json::Json {
    crate::json::Json::Object(
        drive_fields
            .into_iter()
            .map(|(drive_k, drive_v)| (Vec::from(drive_k), drive_v))
            .collect(),
    )
}

fn drive_s(drive_s: &[u8]) -> crate::json::Json {
    crate::json::Json::String(Vec::from(drive_s))
}

fn drive_n(drive_s: &[u8]) -> crate::json::Json {
    crate::json::Json::Number(Vec::from(drive_s))
}

fn drive_a(drive_xs: Vec<crate::json::Json>) -> crate::json::Json {
    crate::json::Json::Array(drive_xs)
}

// OCaml Printexc form of Failure(payload), %S escaping.
fn drive_printexc_failure(drive_msg: &[u8]) -> Vec<u8> {
    let mut drive_out = Vec::from(&b"Failure(\\""[..]);
    for drive_c in drive_msg {
        match drive_c {
            b'"' => drive_out.extend_from_slice(b"\\\\\\""),
            b'\\\\' => drive_out.extend_from_slice(b"\\\\\\\\"),
            b'\\n' => drive_out.extend_from_slice(b"\\\\n"),
            b'\\r' => drive_out.extend_from_slice(b"\\\\r"),
            b'\\t' => drive_out.extend_from_slice(b"\\\\t"),
            0x20..=0x7e => drive_out.push(*drive_c),
            drive_c => drive_out.extend_from_slice(
                format!("\\\\{:03}", drive_c).as_bytes(),
            ),
        }
    }
    drive_out.extend_from_slice(b"\\")");
    drive_out
}

fn drive_raise_text(drive_r: &crate::drive_ui::Raise) -> Vec<u8> {
    match drive_r {
        crate::drive_ui::Raise::Failure(drive_m) => {
            drive_printexc_failure(drive_m)
        }
        crate::drive_ui::Raise::Other(drive_m) => drive_m.clone(),
    }
}

// parse_endpoint/start Err: payload for failwith,
// Printexc form for int_of_string / host Unix_error.
// Reconstruct the oracle Printexc text for comparison.
fn drive_err_text(drive_e: &[u8]) -> Vec<u8> {
    if drive_e.starts_with(b"Failure(\\"")
        || drive_e.starts_with(b"Unix.Unix_error(")
    {
        Vec::from(drive_e)
    } else {
        drive_printexc_failure(drive_e)
    }
}

#[derive(Drop)]
struct DriveFake {
    bound: Vec<i64>,
    next_fd: i64,
    closed: Vec<i64>,
    reads: Vec<Vec<u8>>,
    read_idx: usize,
    writes: Vec<Vec<u8>>,
    accept_queue: Vec<Result<i64, Vec<u8>>>,
    write_cap: i64,
}

fn drive_fake() -> Rc<RefCell<DriveFake>> {
    Rc::new(RefCell::new(DriveFake {
        bound: Vec::new(),
        next_fd: 100,
        closed: Vec::new(),
        reads: Vec::new(),
        read_idx: 0,
        writes: Vec::new(),
        accept_queue: Vec::new(),
        write_cap: 1 << 30,
    }))
}

fn drive_harness(
    drive_log: &Rc<RefCell<Vec<Vec<u8>>>>,
    drive_cap_mode: &Rc<Cell<i64>>,
) -> crate::drive_ui::Harness {
    let drive_l1 = drive_log.clone();
    let drive_m1 = drive_cap_mode.clone();
    let drive_l2 = drive_log.clone();
    let drive_l3 = drive_log.clone();
    let drive_l4 = drive_log.clone();
    let drive_l5 = drive_log.clone();
    crate::drive_ui::Harness {
        capture: Box::new(move || {
            drive_l1.borrow_mut().push(drive_v(b"capture"));
            match drive_m1.get() {
                1 => Err(crate::drive_ui::Raise::Failure(
                    drive_v(b"cap boom"),
                )),
                2 => Err(crate::drive_ui::Raise::Other(drive_v(
                    b"Unix.Unix_error(Unix.EIO, \\"read\\", \\"\\")",
                ))),
                _ => Ok(drive_obj(vec![(b"cap", drive_n(b"1"))])),
            }
        }),
        state: Box::new(move || {
            drive_l2.borrow_mut().push(drive_v(b"state"));
            Ok(drive_obj(vec![(b"st", drive_s(b"idle"))]))
        }),
        snapshot: Box::new(move || {
            drive_l3.borrow_mut().push(drive_v(b"snapshot"));
            Ok(drive_a(vec![drive_s(b"row")]))
        }),
        matches: Box::new(move |drive_text: &[u8]| {
            let mut drive_note = drive_v(b"matches:");
            drive_note.extend_from_slice(drive_text);
            drive_l4.borrow_mut().push(drive_note);
            Ok(drive_text == b"hello")
        }),
        execute: Box::new(
            move |drive_m: &[u8], drive_params: &crate::json::Json| {
                let mut drive_note = drive_v(b"execute:");
                drive_note.extend_from_slice(drive_m);
                drive_note.push(b':');
                drive_note.extend_from_slice(
                    &crate::json::to_string(drive_params),
                );
                drive_l5.borrow_mut().push(drive_note);
                if drive_m == b"ui.type" {
                    Err(drive_v(b"type exploded"))
                } else {
                    Ok(drive_obj(vec![(b"did", drive_s(drive_m))]))
                }
            },
        ),
    }
}

fn drive_drain(drive_log: &Rc<RefCell<Vec<Vec<u8>>>>) -> Vec<u8> {
    let drive_entries =
        std::mem::take(&mut *drive_log.borrow_mut());
    let mut drive_out = Vec::new();
    for (drive_i, drive_entry) in drive_entries.iter().enumerate() {
        if drive_i > 0 {
            drive_out.push(b';');
        }
        drive_out.extend_from_slice(drive_entry);
    }
    drive_out
}

fn drive_frame(drive_fin: bool, drive_opcode: i64, drive_payload: &[u8]) -> Vec<u8> {
    let drive_mask: &[u8] = b"\\x01\\x02\\x03\\x04";
    let drive_len = drive_payload.len();
    let mut drive_b = Vec::new();
    drive_b.push(
        ((if drive_fin { 0x80 } else { 0 }) | drive_opcode) as u8,
    );
    if drive_len < 126 {
        drive_b.push((0x80 | drive_len) as u8);
    } else if drive_len <= 0xffff {
        drive_b.push(0x80 | 126);
        drive_b.push((drive_len >> 8) as u8);
        drive_b.push((drive_len & 0xff) as u8);
    } else {
        drive_b.push(0x80 | 127);
        for drive_i in (0..8).rev() {
            drive_b.push(((drive_len >> (8 * drive_i)) & 0xff) as u8);
        }
    }
    drive_b.extend_from_slice(drive_mask);
    for (drive_i, drive_c) in drive_payload.iter().enumerate() {
        drive_b.push(drive_c ^ drive_mask[drive_i % 4]);
    }
    drive_b
}

fn drive_headers(drive_key: &[u8]) -> Vec<u8> {
    let mut drive_out =
        drive_v(b"GET / HTTP/1.1\\r\\nHost: x\\r\\nSec-WebSocket-Key: ");
    drive_out.extend_from_slice(drive_key);
    drive_out.extend_from_slice(b"\\r\\n\\r\\n");
    drive_out
}

fn drive_pad_headers(drive_total: usize) -> Vec<u8> {
    let drive_prefix: &[u8] =
        b"GET / HTTP/1.1\\r\\nSec-WebSocket-Key: kb\\r\\nX-Pad: ";
    let mut drive_out = Vec::from(drive_prefix);
    drive_out.resize(drive_total, b'a');
    drive_out
}

fn drive_huge_headers() -> Vec<u8> {
    let mut drive_out = drive_v(b"GET / HTTP/1.1\\r\\nX-Pad: ");
    drive_out.resize(drive_out.len() + 70000, b'a');
    drive_out.extend_from_slice(
        b"\\r\\nSec-WebSocket-Key: kbig\\r\\n\\r\\n",
    );
    drive_out
}

fn drive_long_rpc() -> Vec<u8> {
    let mut drive_out = drive_v(
        b"{\\"id\\":31,\\"method\\":\\"ui.matches\\",\\"params\\":{\\"text\\":\\"",
    );
    drive_out.resize(drive_out.len() + 200, b'x');
    drive_out.extend_from_slice(b"\\"}}");
    drive_out
}

#[derive(Drop)]
struct DriveCtx {
    server: crate::drive_ui::DriveUi,
    fake: Rc<RefCell<DriveFake>>,
    log: Rc<RefCell<Vec<Vec<u8>>>>,
    cap_mode: Rc<Cell<i64>>,
}

fn drive_try_handle(
    drive_ctx: &mut DriveCtx,
    drive_label: &str,
    drive_method: &[u8],
    drive_params: crate::json::Json,
) {
    drive_drain(&drive_ctx.log);
    match crate::drive_ui::handle(
        &mut drive_ctx.server,
        drive_method,
        &drive_params,
    ) {
        Ok(drive_j) => {
            let mut drive_out = drive_v(b"ok:");
            drive_out.extend_from_slice(&crate::json::to_string(&drive_j));
            p(drive_label, &drive_out);
        }
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_raise_text(&drive_e));
            p(drive_label, &drive_out);
        }
    }
    let drive_log = drive_drain(&drive_ctx.log);
    p(&format!("{}.log", drive_label), &drive_log);
}

fn drive_dispatch(
    drive_ctx: &mut DriveCtx,
    drive_label: &str,
    drive_mode: &str,
    drive_input: &[u8],
) {
    drive_drain(&drive_ctx.log);
    let drive_sent: Rc<RefCell<Vec<Vec<u8>>>> =
        Rc::new(RefCell::new(Vec::new()));
    let drive_sent2 = drive_sent.clone();
    let drive_log2 = drive_ctx.log.clone();
    let drive_mode = drive_v(drive_mode.as_bytes());
    let mut drive_send = move |drive_s: &[u8]| {
        let mut drive_note = drive_v(b"send:");
        drive_note.extend_from_slice(drive_s);
        drive_log2.borrow_mut().push(drive_note);
        if drive_mode == b"fail" {
            Err(crate::drive_ui::Raise::Failure(drive_v(b"send boom")))
        } else if drive_mode == b"fail-once"
            && drive_sent2.borrow().is_empty()
        {
            drive_sent2.borrow_mut().push(Vec::from(drive_s));
            Err(crate::drive_ui::Raise::Failure(drive_v(b"send boom")))
        } else if drive_mode == b"unix" {
            Err(crate::drive_ui::Raise::Other(drive_v(
                b"Unix.Unix_error(Unix.EPIPE, \\"write\\", \\"\\")",
            )))
        } else {
            drive_sent2.borrow_mut().push(Vec::from(drive_s));
            Ok(())
        }
    };
    match crate::drive_ui::dispatch(
        &mut drive_ctx.server,
        &mut drive_send,
        drive_input,
    ) {
        Ok(()) => p(drive_label, b"ok"),
        Err(drive_e) => {
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_raise_text(&drive_e));
            p(drive_label, &drive_out);
        }
    }
    let drive_joined = drive_cat(
        drive_sent
            .borrow()
            .iter()
            .enumerate()
            .flat_map(|(drive_i, drive_s)| {
                if drive_i > 0 {
                    vec![drive_v(b"\\n"), drive_s.clone()]
                } else {
                    vec![drive_s.clone()]
                }
            })
            .collect(),
    );
    p(&format!("{}.sent", drive_label), &drive_joined);
    let drive_log = drive_drain(&drive_ctx.log);
    p(&format!("{}.log", drive_label), &drive_log);
}

fn drive_serve(
    drive_ctx: &mut DriveCtx,
    drive_label: &str,
    drive_chunks: Vec<Vec<u8>>,
) {
    drive_drain(&drive_ctx.log);
    let mut drive_client = crate::drive_ui::make_client();
    let mut drive_writes: Vec<Vec<u8>> = Vec::new();
    let mut drive_closed = false;
    for drive_chunk in &drive_chunks {
        let mut drive_off = 0;
        while drive_off < drive_chunk.len() {
            let drive_end =
                (drive_off + 4096).min(drive_chunk.len());
            let drive_step = crate::drive_ui::client_feed(
                &mut drive_ctx.server,
                &mut drive_client,
                &drive_chunk[drive_off..drive_end],
            );
            drive_writes.extend(drive_step.writes);
            drive_closed = drive_step.closed;
            drive_off = drive_end;
        }
    }
    p(drive_label, &drive_cat(drive_writes));
    pb(&format!("{}.closed", drive_label), drive_closed);
    let drive_log = drive_drain(&drive_ctx.log);
    p(&format!("{}.log", drive_label), &drive_log);
}

fn drive_run() {
    let drive_log: Rc<RefCell<Vec<Vec<u8>>>> =
        Rc::new(RefCell::new(Vec::new()));
    let drive_cap_mode = Rc::new(Cell::new(0i64));
    let drive_fake_state = drive_fake();
    // start the main server through the fake host
    let drive_server = {
        let drive_f1 = drive_fake_state.clone();
        let drive_f2 = drive_fake_state.clone();
        let drive_f3 = drive_fake_state.clone();
        let drive_f4 = drive_fake_state.clone();
        let drive_f5 = drive_fake_state.clone();
        let drive_f6 = drive_fake_state.clone();
        let mut drive_write = move |drive_fd: i64, drive_text: &[u8]| {
            let _ = drive_fd;
            let mut drive_st = drive_f1.borrow_mut();
            let drive_n =
                (drive_text.len() as i64).min(drive_st.write_cap);
            drive_st
                .writes
                .push(Vec::from(&drive_text[..drive_n as usize]));
            Ok(drive_n)
        };
        let mut drive_read = move |drive_fd: i64, drive_cap: i64| {
            let _ = (drive_fd, drive_cap);
            let mut drive_st = drive_f2.borrow_mut();
            if drive_st.read_idx < drive_st.reads.len() {
                let drive_chunk =
                    drive_st.reads[drive_st.read_idx].clone();
                drive_st.read_idx += 1;
                Ok(drive_chunk)
            } else {
                Ok(Vec::new())
            }
        };
        let mut drive_close = move |drive_fd: i64| {
            let mut drive_st = drive_f3.borrow_mut();
            drive_st.bound.retain(|drive_p| *drive_p != drive_fd);
            drive_st.closed.push(drive_fd);
            Ok(())
        };
        let mut drive_listen = move |drive_port: i64| {
            let mut drive_st = drive_f4.borrow_mut();
            let drive_trunc = drive_port & 0xffff;
            let drive_bound_port =
                if drive_trunc == 0 { 4242 } else { drive_trunc };
            if drive_st.bound.contains(&drive_bound_port) {
                return Err(drive_v(
                    b"Unix.Unix_error(Unix.EADDRINUSE, \\"bind\\", \\"\\")",
                ));
            }
            drive_st.bound.push(drive_bound_port);
            let drive_fd = drive_st.next_fd;
            drive_st.next_fd += 1;
            // remember bound port under the fd number too
            drive_st.bound.push(drive_fd);
            Ok(drive_fd)
        };
        let mut drive_accept = move |drive_fd: i64| {
            let _ = drive_fd;
            let mut drive_st = drive_f5.borrow_mut();
            if drive_st.accept_queue.is_empty() {
                Err(drive_v(
                    b"Unix.Unix_error(Unix.EAGAIN, \\"accept\\", \\"\\")",
                ))
            } else {
                drive_st.accept_queue.remove(0)
            }
        };
        let mut drive_getsockname = move |drive_fd: i64| {
            let _ = drive_fd;
            let drive_st = drive_f6.borrow();
            // last bound port recorded before the fd marker
            let drive_port = drive_st
                .bound
                .iter()
                .rev()
                .find(|drive_p| **drive_p < 100 || **drive_p > 1000)
                .copied();
            Ok(drive_port)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_write,
            read: &mut drive_read,
            close: &mut drive_close,
            listen: &mut drive_listen,
            accept: &mut drive_accept,
            getsockname: &mut drive_getsockname,
        };
        crate::drive_ui::start(
            &mut drive_host,
            b"ws://127.0.0.1:0",
            b"9.9",
            drive_harness(&drive_log, &drive_cap_mode),
        )
        .unwrap()
    };
    let mut drive_ctx = DriveCtx {
        server: drive_server,
        fake: drive_fake_state,
        log: drive_log,
        cap_mode: drive_cap_mode,
    };
    let drive_caps = crate::drive_ui::capabilities();
    let mut drive_caps_joined = Vec::new();
    for (drive_i, drive_cap) in drive_caps.iter().enumerate() {
        if drive_i > 0 {
            drive_caps_joined.push(b',');
        }
        drive_caps_joined.extend_from_slice(drive_cap);
    }
    p("capabilities", &drive_caps_joined);
    pi("capabilities.n", drive_caps.len() as i64);
'''

def rust_str(s):
    return 'b"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'

def rust_bytes(s):
    out = 'b"'
    for ch in s:
        o = ord(ch)
        if ch == '"': out += '\\"'
        elif ch == '\\': out += '\\\\'
        elif ch == '\n': out += '\\n'
        elif ch == '\r': out += '\\r'
        elif ch == '\t': out += '\\t'
        elif 32 <= o < 127: out += ch
        else: out += '\\x%02x' % o
    return out + '"'

r = [rattle_head]
for label, method, params in handle_cases:
    r.append(f'    drive_try_handle(&mut drive_ctx, "{label}", '
             f'{rust_str(method)}, {params[1]});')
r.append('    drive_ctx.cap_mode.set(1);')
r.append('    drive_try_handle(&mut drive_ctx, "h.capture-fail", '
         'b"ui.capture", drive_obj(vec![]));')
r.append('    drive_ctx.cap_mode.set(2);')
r.append('    drive_try_handle(&mut drive_ctx, "h.capture-unix", '
         'b"ui.capture", drive_obj(vec![]));')
r.append('    drive_ctx.cap_mode.set(0);')
for label, mode, inp in dispatch_cases:
    r.append(f'    drive_dispatch(&mut drive_ctx, "{label}", "{mode}", '
             f'{rust_str(inp)});')
r.append('    drive_ctx.cap_mode.set(1);')
r.append('    drive_dispatch(&mut drive_ctx, "d.capture-fail-id", "ok", '
         + rust_str('{"id":4,"method":"ui.capture"}') + ');')
r.append('    drive_dispatch(&mut drive_ctx, "d.capture-fail-noid", "ok", '
         + rust_str('{"method":"ui.capture"}') + ');')
r.append('    drive_ctx.cap_mode.set(2);')
r.append('    drive_dispatch(&mut drive_ctx, "d.capture-unix-id", "ok", '
         + rust_str('{"id":4,"method":"ui.capture"}') + ');')
r.append('    drive_ctx.cap_mode.set(0);')
for i, e in enumerate(endpoints):
    r.append(f'''    match crate::drive_ui::parse_endpoint({rust_str(e)}) {{
        Ok(drive_n) => pi("ep.{i}", drive_n),
        Err(drive_e) => {{
            let mut drive_out = drive_v(b"err:");
            drive_out.extend_from_slice(&drive_err_text(&drive_e));
            p("ep.{i}", &drive_out);
        }}
    }}''')
for label, headers, name in header_cases:
    hs = "vec![" + ", ".join(f"drive_v({rust_bytes(h)})" for h in headers) + "]"
    r.append(f'''    match crate::drive_ui::header_value(&{hs}, {rust_bytes(name)}) {{
        Some(drive_vv) => {{
            let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv);
            p("{label}", &drive_out);
        }}
        None => p("{label}", b"N"),
    }}''')
r.append('''    match crate::drive_ui::string_field(
        &drive_obj(vec![(b"a", drive_s(b"v"))]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.ok", &drive_out); }
        None => p("sf.ok", b"N"),
    }
    match crate::drive_ui::string_field(
        &drive_obj(vec![(b"a", drive_n(b"1"))]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.num", &drive_out); }
        None => p("sf.num", b"N"),
    }
    match crate::drive_ui::string_field(&drive_obj(vec![]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.absent", &drive_out); }
        None => p("sf.absent", b"N"),
    }
    match crate::drive_ui::string_field(&drive_a(vec![]), b"a") {
        Some(drive_vv) => { let mut drive_out = drive_v(b"S:");
            drive_out.extend_from_slice(&drive_vv); p("sf.nonobj", &drive_out); }
        None => p("sf.nonobj", b"N"),
    }''')
for label, chunks, mode in serve_cases:
    if mode:
        r.append(f'    drive_ctx.cap_mode.set({mode});')
    cs = "vec![" + ", ".join(c[1] for c in chunks) + "]"
    r.append(f'    drive_serve(&mut drive_ctx, "{label}", {cs});')
    if mode:
        r.append('    drive_ctx.cap_mode.set(0);')
r.append(r'''    // write_all with a partial-write host (3 bytes/call)
    {
        drive_ctx.fake.borrow_mut().write_cap = 3;
        drive_ctx.fake.borrow_mut().writes.clear();
        let drive_f1 = drive_ctx.fake.clone();
        let mut drive_write = move |drive_fd: i64, drive_text: &[u8]| {
            let _ = drive_fd;
            let mut drive_st = drive_f1.borrow_mut();
            let drive_n =
                (drive_text.len() as i64).min(drive_st.write_cap);
            drive_st
                .writes
                .push(Vec::from(&drive_text[..drive_n as usize]));
            Ok(drive_n)
        };
        let mut drive_noop_read =
            |drive_fd: i64, drive_cap: i64| {
                let _ = (drive_fd, drive_cap);
                Ok(Vec::new())
            };
        let mut drive_noop_close = |drive_fd: i64| {
            let _ = drive_fd;
            Ok(())
        };
        let mut drive_noop_listen = |drive_port: i64| {
            let _ = drive_port;
            Ok(0)
        };
        let mut drive_noop_accept = |drive_fd: i64| {
            let _ = drive_fd;
            Err(drive_v(b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")"))
        };
        let mut drive_noop_name = |drive_fd: i64| {
            let _ = drive_fd;
            Ok(None)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_write,
            read: &mut drive_noop_read,
            close: &mut drive_noop_close,
            listen: &mut drive_noop_listen,
            accept: &mut drive_noop_accept,
            getsockname: &mut drive_noop_name,
        };
        crate::drive_ui::write_all(
            &mut drive_host,
            7,
            b"hello world, drive",
        )
        .unwrap();
        let drive_data =
            drive_cat(drive_ctx.fake.borrow().writes.clone());
        assert!(drive_ctx.fake.borrow().writes.len() == 6);
        p("writeall.data", &drive_data);
        drive_ctx.fake.borrow_mut().write_cap = 1 << 30;
    }
    // start/stop through the fake host
    p("start.url-prefix", &drive_ctx.server.url[..15]);
    pb(
        "start.port-nonzero",
        crate::drive_ui::parse_endpoint(&drive_ctx.server.url)
            .unwrap()
            > 0,
    );
    for drive_endpoint in [
        &b"ws://127.0.0.1:99999"[..],
        b"ws://127.0.0.1:-1",
        b"ws://127.0.0.1:abc",
        b"bad",
    ] {
        let drive_label = format!(
            "start.{}",
            String::from_utf8_lossy(drive_endpoint)
        );
        let drive_f1 = drive_ctx.fake.clone();
        let drive_f2 = drive_ctx.fake.clone();
        let mut drive_noop_write =
            |drive_fd: i64, drive_text: &[u8]| {
                let _ = (drive_fd, drive_text);
                Ok(drive_text.len() as i64)
            };
        let mut drive_noop_read =
            |drive_fd: i64, drive_cap: i64| {
                let _ = (drive_fd, drive_cap);
                Ok(Vec::new())
            };
        let drive_f3 = drive_ctx.fake.clone();
        let mut drive_close = move |drive_fd: i64| {
            drive_f3.borrow_mut().closed.push(drive_fd);
            Ok(())
        };
        let mut drive_listen = move |drive_port: i64| {
            let mut drive_st = drive_f1.borrow_mut();
            let drive_trunc = drive_port & 0xffff;
            let drive_bound_port =
                if drive_trunc == 0 { 4242 } else { drive_trunc };
            if drive_st.bound.contains(&drive_bound_port) {
                return Err(drive_v(
                    b"Unix.Unix_error(Unix.EADDRINUSE, \"bind\", \"\")",
                ));
            }
            drive_st.bound.push(drive_bound_port);
            let drive_fd = drive_st.next_fd;
            drive_st.next_fd += 1;
            drive_st.bound.push(drive_fd);
            Ok(drive_fd)
        };
        let mut drive_noop_accept = |drive_fd: i64| {
            let _ = drive_fd;
            Err(drive_v(b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")"))
        };
        let mut drive_getsockname = move |drive_fd: i64| {
            let _ = drive_fd;
            let drive_st = drive_f2.borrow();
            let drive_port = drive_st
                .bound
                .iter()
                .rev()
                .find(|drive_p| **drive_p < 100 || **drive_p > 1000)
                .copied();
            Ok(drive_port)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_noop_write,
            read: &mut drive_noop_read,
            close: &mut drive_close,
            listen: &mut drive_listen,
            accept: &mut drive_noop_accept,
            getsockname: &mut drive_getsockname,
        };
        match crate::drive_ui::start(
            &mut drive_host,
            drive_endpoint,
            b"v",
            drive_harness(&drive_ctx.log, &drive_ctx.cap_mode),
        ) {
            Ok(mut drive_s) => {
                p(&drive_label, &drive_s.url.clone());
                crate::drive_ui::stop(&mut drive_host, &mut drive_s);
            }
            Err(drive_e) => {
                let mut drive_out = drive_v(b"err:");
                drive_out.extend_from_slice(&drive_err_text(&drive_e));
                p(&drive_label, &drive_out);
            }
        }
    }
    // double bind + serve_client driver + accept_step
    {
        drive_drain(&drive_ctx.log);
        drive_ctx.fake.borrow_mut().reads = vec![drive_cat(vec![
            drive_headers(b"kloop"),
            drive_frame(
                true,
                1,
                b"{\"id\":30,\"method\":\"ui.state\"}",
            ),
        ])];
        drive_ctx.fake.borrow_mut().read_idx = 0;
        drive_ctx.fake.borrow_mut().writes.clear();
        drive_ctx.fake.borrow_mut().accept_queue = vec![
            Ok(55),
            Err(drive_v(
                b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")",
            )),
        ];
        let drive_f1 = drive_ctx.fake.clone();
        let drive_f2 = drive_ctx.fake.clone();
        let drive_f3 = drive_ctx.fake.clone();
        let drive_f4 = drive_ctx.fake.clone();
        let drive_f5 = drive_ctx.fake.clone();
        let drive_f6 = drive_ctx.fake.clone();
        let mut drive_write = move |drive_fd: i64, drive_text: &[u8]| {
            let _ = drive_fd;
            drive_f1
                .borrow_mut()
                .writes
                .push(Vec::from(drive_text));
            Ok(drive_text.len() as i64)
        };
        let mut drive_read = move |drive_fd: i64, drive_cap: i64| {
            let _ = (drive_fd, drive_cap);
            let mut drive_st = drive_f2.borrow_mut();
            if drive_st.read_idx < drive_st.reads.len() {
                let drive_chunk =
                    drive_st.reads[drive_st.read_idx].clone();
                drive_st.read_idx += 1;
                Ok(drive_chunk)
            } else {
                Ok(Vec::new())
            }
        };
        let mut drive_close = move |drive_fd: i64| {
            drive_f3.borrow_mut().closed.push(drive_fd);
            Ok(())
        };
        let mut drive_listen = move |drive_port: i64| {
            let mut drive_st = drive_f4.borrow_mut();
            let drive_trunc = drive_port & 0xffff;
            let drive_bound_port =
                if drive_trunc == 0 { 4242 } else { drive_trunc };
            if drive_st.bound.contains(&drive_bound_port) {
                return Err(drive_v(
                    b"Unix.Unix_error(Unix.EADDRINUSE, \"bind\", \"\")",
                ));
            }
            drive_st.bound.push(drive_bound_port);
            let drive_fd = drive_st.next_fd;
            drive_st.next_fd += 1;
            drive_st.bound.push(drive_fd);
            Ok(drive_fd)
        };
        let mut drive_accept = move |drive_fd: i64| {
            let _ = drive_fd;
            let mut drive_st = drive_f5.borrow_mut();
            if drive_st.accept_queue.is_empty() {
                Err(drive_v(
                    b"Unix.Unix_error(Unix.EAGAIN, \"accept\", \"\")",
                ))
            } else {
                drive_st.accept_queue.remove(0)
            }
        };
        let mut drive_getsockname = move |drive_fd: i64| {
            let _ = drive_fd;
            let drive_st = drive_f6.borrow();
            let drive_port = drive_st
                .bound
                .iter()
                .rev()
                .find(|drive_p| **drive_p < 100 || **drive_p > 1000)
                .copied();
            Ok(drive_port)
        };
        let mut drive_host = crate::drive_ui::Host {
            write: &mut drive_write,
            read: &mut drive_read,
            close: &mut drive_close,
            listen: &mut drive_listen,
            accept: &mut drive_accept,
            getsockname: &mut drive_getsockname,
        };
        // second start on the main server's bound port fails
        match crate::drive_ui::start(
            &mut drive_host,
            b"ws://127.0.0.1:4242",
            b"v",
            drive_harness(&drive_ctx.log, &drive_ctx.cap_mode),
        ) {
            Ok(mut drive_s) => {
                let mut drive_out = drive_v(b"ok:");
                drive_out.extend_from_slice(&drive_s.url.clone());
                p("start.double-bind", &drive_out);
                crate::drive_ui::stop(&mut drive_host, &mut drive_s);
            }
            Err(drive_e) => {
                let mut drive_out = drive_v(b"err:");
                drive_out.extend_from_slice(&drive_err_text(&drive_e));
                p("start.double-bind", &drive_out);
            }
        }
        assert!(
            crate::drive_ui::accept_step(
                &mut drive_host,
                &drive_ctx.server
            ) == crate::drive_ui::AcceptStep::Spawn(55)
        );
        assert!(
            crate::drive_ui::accept_step(
                &mut drive_host,
                &drive_ctx.server
            ) == crate::drive_ui::AcceptStep::Retry
        );
        crate::drive_ui::serve_client(
            &mut drive_host,
            &mut drive_ctx.server,
            55,
        );
        let drive_data =
            drive_cat(drive_ctx.fake.borrow().writes.clone());
        p("serve-driver.writes", &drive_data);
        assert!(drive_ctx.fake.borrow().closed.contains(&55));
        crate::drive_ui::stop(
            &mut drive_host,
            &mut drive_ctx.server,
        );
        assert!(
            crate::drive_ui::accept_step(
                &mut drive_host,
                &drive_ctx.server
            ) == crate::drive_ui::AcceptStep::Stopped
        );
        crate::drive_ui::stop(
            &mut drive_host,
            &mut drive_ctx.server,
        );
        p("start.stop-twice", b"ok");
        let drive_log = drive_drain(&drive_ctx.log);
        p("serve-driver.log", &drive_log);
    }
    p("done", b"done");
}
''')
(here / "drive_ui_rattle.inc").write_text("\n".join(r))
print("generated drive_ui_oracle.inc drive_ui_rattle.inc")
print("handle", len(handle_cases), "dispatch", len(dispatch_cases),
      "endpoints", len(endpoints), "headers", len(header_cases),
      "serve", len(serve_cases))
