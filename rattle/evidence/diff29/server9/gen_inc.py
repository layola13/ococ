#!/usr/bin/env python3
# Generate slice29 server9 differential inc pair from shared
# case tables (probe scenarios + supplements). Oracle inc
# defines slice29_server9_run (), rattle inc defines
# fn slice29_server9_run(); outputs byte-identical, hex for
# non-ASCII. Helpers are s29_-prefixed on both sides so the
# pair composes with sibling slice29 pieces.
import pathlib

here = pathlib.Path(__file__).resolve().parent

STATIC = ["", "assets/", "assets", "assetsx/", "xassets/", "assets/a.js",
          "ASSETS/a", "LICENSE", "LICENSE/x", "license", "app.js",
          "app.js ", " app.js", "favicon.ico", "themes.json",
          "fonts/", "spell/", "spelling/", "i18n/en.json", "math/",
          "_assets/x", "snippets", "sounds/a.mp3", "icons",
          "manifest.webmanifest", "sw.js", "warm.js", "boot.js",
          "mermaid.wasm", "THIRD_PARTY_NOTICES.md",
          "third_party_notices.md", "index.html", "a/b/c",
          "assets//", "fonts/x.woff2", "LICENSE ", "app_bg.wasm",
          "highlights.wasm", "spell.wasm"]
WEB = ["", "/", "/assets/a", "assets/a", "//assets/a", "/LICENSE",
       "LICENSE", "//LICENSE", "/index.html", "/favicon.ico",
       "///assets/a", "/assets", "/\xffassets/a", "/fonts/",
       "fonts/", "/spell/x.dic"]
CT = ["", "x", ".js", "js", "x.js", "x.JS", "x.mjs", "x.css",
      "x.html", "x.htm", "x.json", "x.map", "x.webmanifest",
      "x.wasm", "x.svg", "x.svg.body", "x.SVG.BODY", "x.body",
      "x.dic", "x.aff", "x.png", "x.jpg", "x.jpeg", "x.gif",
      "x.webp", "x.ico", "x.woff2", "x.woff", "x.ttf", "x.md",
      "x.txt", "x.mp3", "x.wav", "x.mp4", "x.webm", "x.opus",
      "x.ogg", "x.flac", "x.pdf", "x.avif", "x.bmp", "x.csv",
      "x.xml", "x.otf", "x.eot", "x.js ", "x.js/evil",
      "x.html.js", "x.js.html", "dir/x.PNG?v=1", "\xc3\xa9.JS",
      "x.tar.gz", ".dic", "x.dic.txt", "x.txt.dic",
      "x.MJS", "x.WOFF2", "x.JPEG", "x.MD", "x.AFF", "a.b/c",
      "x..js", "..js", "x.js.js", "x.json.map", "x.map.json"]
TP = ["",
      "no needle here",
      '<script id="oc-theme-preload-script">BODY</script>',
      '<script id="oc-theme-preload-script" src="x.js">BODY</script>',
      '<script src="x.js" id="oc-theme-preload-script">BODY</script>',
      '<SCRIPT ID="OC-THEME-PRELOAD-SCRIPT">BoDy</SCRIPT>',
      "oc-theme-preload-script>plain</script>",
      "xx oc-theme-preload-script>plain</script>tail",
      "<div src=x> oc-theme-preload-script>b</script>",
      '<div src=x><script id="oc-theme-preload-script">b</script>',
      '<script id="oc-theme-preload-script"></script>',
      '<script id="oc-theme-preload-script">unclosed',
      '<script id="oc-theme-preload-script"',
      '<script id="oc-theme-preload-script">a</scriptx>b</script>',
      '<script id="oc-theme-preload-script">a</ script>b',
      '<script xsrc="y" id="oc-theme-preload-script">b</script>',
      '<script src ="y" id="oc-theme-preload-script">b</script>',
      '<script SRC="y" id="oc-theme-preload-script">b</script>',
      '<script src="oc-theme-preload-script">b</script>',
      "src=oc-theme-preload-script>b</script>",
      "<oc-theme-preload-script>b</script>",
      "oc-theme-preload-script",
      "oc-theme-preload-scrip> b </script>",
      '<script id="oc-theme-preload-script">first</script>'
      '<script id="oc-theme-preload-script">second</script>',
      '<script src="x" id="oc-theme-preload-script">first</script>'
      '<script id="oc-theme-preload-script">second</script>',
      '<script id="oc-theme-preload-script">a<script>b</script>c</script>',
      'a>b<oc-theme-preload-script data-x="1>2">body</script>',
      "<script id='oc-theme-preload-script'>sq</script>",
      '\xff<script id="oc-theme-preload-script">\xfe</script>',
      '<script id="oc-theme-preload-script">line1\nline2</script >',
      "text <b>bold</b> oc-theme-preload-script>after</script>",
      '<script id="oc-theme-preload-script">x</ScRiPt>',
      "oc-theme-preload-script></script>",
      '< script id="oc-theme-preload-script">sp</script>',
      "oc-theme-preload-scriptoc-theme-preload-script>b</script>",
      "<src oc-theme-preload-script>b</script>",
      "<src= oc-theme-preload-script>b</script>",
      "<script id=oc-theme-preload-script>b</script>",
      "oc-theme-preload-script > spaced </script>",
      '<script id="oc-theme-preload-script">a>b</script>',
      "<<oc-theme-preload-script>b</script>",
      "a<src=x oc-theme-preload-script>b</script>"]
ETAG = [("", False), ("", True), ("abcde", False), ("000000", False),
        ("ffffff", False), ("0123456789a", False),
        ("0123456789ab", False),
        ("0123456789abcdef01234567", False),
        ("0123456789abcdef01234567", True),
        ("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", False),
        ("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", True),
        ("ABCDEF012345", False), ("zz0000", False),
        ("0000zz000000", False), ("000000z", False),
        ("000000zzzzz", False), ("0000000000zz", False),
        ("0_0000", False), ("_10000", False), ("+10000", False),
        (" 10000", False), ("0x0000", False), ("f_0000", False),
        ("_f0000", False), ("__0000", False), ("00000_", False),
        ("\xff\xfe\xfd\xfc\xfb\xfa", False)]
# digest lengths 0..30 of a repeating hex pattern
_pat = "0123456789abcdef" * 2
ETAG += [(_pat[:n], n % 2 == 0) for n in range(31)]
INM = [(None, '"a"'), ("*", '"a"'), (" * ", '"a"'), ("\t*\n", '"a"'),
       ("\x0c*\x0c", '"a"'), ("\x0b*\x0b", '"a"'), ('"a"', '"a"'),
       ('"a"', '"b"'), ('"a", "b"', '"b"'), ('W/"a"', '"a"'),
       ('"a"', 'W/"a"'), ('W/"a"', 'W/"a"'), ('"a"', 'w/"a"'),
       ("a", '"a"'), ("", '"a"'), ("   ", '"a"'), ('"*"', '"a"'),
       ('"*"', '"*"'), ('*, "a"', '"a"'), ('*, "b"', '"a"'),
       ('"a', '"a"'), ('"a" junk "b"', '"b"'), ('"a\\"b"', '"a\\"'),
       ('""', '""'), ('"a"', "a"), ("*", "a"), ('"a"', "W/a"),
       ('W/ "a"', '"a"'), ('"a","a"', '"a"'), ('"-br"', '"x-br"'),
       ('"x-br"', '"x-br"'), ('"a"', 'W/W/"a"'),
       ('W/W/"a"', '"a"'), ('"a" "b" "c"', '"c"'),
       ('xyz"a"xyz', '"a"'), ('"a"x"b', '"b"')]
BR = [None, "", "br", "BR", " br ", "gzip", "gzip, br", "br;q=0",
      "br;q=0.", "br;q=0.0", "br;q=0.00", "br;q=0.01", "br;q=00",
      "br;q=1", "br;q=", "br;q=.", "br;q=0x", "br; q =0",
      "br;q=0 ", "br;Q=0", "br;q=0;q=1", "br;q=1;q=0",
      "gzip, br;q=0, br", "brx", "xbr", ";br", "br;",
      "br;q=0.0001", "br;q=0.0000", "\tbr\t;\tq=0\t",
      "deflate, gzip;q=1.0, *;q=0.5", "br;q=0,br;q=0",
      "br ;q=0", "br;foo=bar", "br;foo=q=0", ",br", "br,", "b r",
      "br;q=-0", "br;q=0.0000000001", "BR;Q=0.0, br;q=0.5",
      "br;q=0..0", "br;q=0.0.0", "br;;q=0", "br;q=0, gzip"]

def ocaml_str(s):
    out = []
    for ch in s:
        o = ord(ch)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif 32 <= o < 127:
            out.append(ch)
        else:
            out.append("\\%03d" % o)
    return '"' + "".join(out) + '"'

def rust_str(s):
    out = []
    for ch in s:
        o = ord(ch)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif 32 <= o < 127:
            out.append(ch)
        else:
            out.append("\\x%02x" % o)
    return 'b"' + "".join(out) + '"'

def ocaml_list(items):
    return "[ " + "; ".join(ocaml_str(x) for x in items) + " ]"

def rust_list(items):
    return "&[" + ", ".join(rust_str(x) + " as &[u8]" for x in items) + "]"

oracle = r'''(* Slice 29 differential driver (oracle side): server9
   (352 lines, deps Json only). Scenario-for-scenario mirror
   of slice29_server9_rattle.inc; probe scenarios from
   probe_server9.ml plus supplements. Generated by
   gen_inc.py from shared tables. Prints hex so non-ASCII
   bytes are exact. Compile beside verbatim copies of
   cat-sla lib/json.ml and lib/server9.ml:
   ocamlc -w -a -thread unix.cma threads.cma json.ml
     server9.ml oracle_main.ml
   where oracle_main.ml is this file plus
   let () = slice29_server9_run (). *)
module S29 = Server9

let s29_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s29_p l s = Printf.printf "%s %s\n" l (s29_hex s)
let s29_pi l i = Printf.printf "%s %d\n" l i
let s29_pb l b = Printf.printf "%s %b\n" l b
let s29_pl l xs = s29_p l (String.concat "|" xs)
let s29_po l = function None -> s29_p l "<none>" | Some s -> s29_p l s
let s29_poi l = function
  | None -> s29_p l "<none>" | Some i -> s29_pi l i

let s29_ev t seq =
  { S29.ev_type = t; ev_data = Json.String t; ev_seq = seq }

let s29_ev_repr = function
  | None -> "<none>"
  | Some e ->
      e.S29.ev_type ^ ":" ^ string_of_int e.S29.ev_seq ^ ":"
      ^ Json.to_string e.S29.ev_data

(* wait-idle state from the public fields; when idle the
   blocking call itself is exercised and must return. *)
let s29_wait_state l f =
  if f.S29.draining || S29.follow_pending_length f > 0 then
    s29_p l "waiting"
  else begin
    S29.follow_wait_idle f;
    s29_p l "idle"
  end

let slice29_server9_run () =
  s29_pi "retry-after" S29.retry_after_ms;
  let f = S29.make_follow () in
  s29_pi "f0.len" (S29.follow_pending_length f);
  s29_p "f0.peek" (s29_ev_repr (S29.follow_peek f));
  s29_p "f0.deq" (s29_ev_repr (S29.follow_dequeue f));
  s29_poi "f0.seq" (S29.follow_seq f);
  s29_pl "f0.unchecked" (S29.unchecked_ids f);
  s29_pb "f0.draining" f.S29.draining;
  s29_pi "f0.retry-at" f.S29.retry_at;
  s29_wait_state "f0.wait" f;
  s29_pb "f0.retry-due-0" (S29.retry_due f ~now_ms:0);
  s29_pb "f0.catchup-0" (S29.catch_up_needed f ~latest:0);
  let a = s29_ev "a" 1 and b = s29_ev "b" 2 and c = s29_ev "c" 3 in
  s29_pb "f1.enq-a-start" (S29.follow_enqueue f a);
  s29_pb "f1.enq-b-start" (S29.follow_enqueue f b);
  s29_pi "f1.len" (S29.follow_pending_length f);
  s29_p "f1.peek" (s29_ev_repr (S29.follow_peek f));
  s29_pb "f1.peek-same"
    (match S29.follow_peek f with Some e -> e == a | None -> false);
  s29_pi "f1.len-after-peek" (S29.follow_pending_length f);
  s29_wait_state "f1.wait" f;
  s29_p "f1.deq1" (s29_ev_repr (S29.follow_dequeue f));
  s29_pb "f1.enq-c-start" (S29.follow_enqueue f c);
  s29_p "f1.deq2" (s29_ev_repr (S29.follow_dequeue f));
  s29_p "f1.deq3" (s29_ev_repr (S29.follow_dequeue f));
  s29_wait_state "f1.wait-draining-empty" f;
  s29_p "f1.deq-empty" (s29_ev_repr (S29.follow_dequeue f));
  s29_wait_state "f1.wait-after-empty-deq" f;
  s29_pb "f1.enq-again-start" (S29.follow_enqueue f a);
  let d = s29_ev "d" 4 in
  s29_pb "f2.enq-d-start" (S29.follow_enqueue f d);
  S29.follow_clear f;
  s29_pi "f2.len-after-clear" (S29.follow_pending_length f);
  s29_pb "f2.draining-after-clear" f.S29.draining;
  s29_wait_state "f2.wait-after-clear" f;
  s29_pb "f2.enq-after-clear-start" (S29.follow_enqueue f d);
  s29_p "f2.deq" (s29_ev_repr (S29.follow_dequeue f));
  s29_p "f2.deq-empty" (s29_ev_repr (S29.follow_dequeue f));
  s29_pb "f2.enq-after-empty-deq" (S29.follow_enqueue f d);
  ignore (S29.follow_dequeue f);
  ignore (S29.follow_dequeue f);
  (* FIFO order + identity through dequeue *)
  let fq = S29.make_follow () in
  let evs =
    List.map (fun i -> s29_ev ("e" ^ string_of_int i) i) [5; 4; 3; 2; 1]
  in
  List.iteri
    (fun i e ->
      s29_pb (Printf.sprintf "fq.enq%d" i) (S29.follow_enqueue fq e))
    evs;
  List.iteri
    (fun i e ->
      let got = S29.follow_dequeue fq in
      s29_p (Printf.sprintf "fq.deq%d" i) (s29_ev_repr got);
      s29_pb (Printf.sprintf "fq.same%d" i)
        (match got with Some g -> g == e | None -> false))
    evs;
  (* drop_head physical identity *)
  let f2 = S29.make_follow () in
  let x = s29_ev "x" 10 and y = s29_ev "y" 11 in
  let x_twin = s29_ev "x" 10 in
  ignore (S29.follow_enqueue f2 x);
  ignore (S29.follow_enqueue f2 y);
  S29.follow_drop_head f2 x_twin;
  s29_pi "f3.len-after-twin-drop" (S29.follow_pending_length f2);
  s29_p "f3.peek-after-twin" (s29_ev_repr (S29.follow_peek f2));
  S29.follow_drop_head f2 y;
  s29_pi "f3.len-after-nonhead-drop" (S29.follow_pending_length f2);
  S29.follow_drop_head f2 x;
  s29_pi "f3.len-after-head-drop" (S29.follow_pending_length f2);
  s29_pb "f3.draining-after-drop" f2.S29.draining;
  s29_p "f3.peek" (s29_ev_repr (S29.follow_peek f2));
  S29.follow_drop_head f2 x;
  s29_pi "f3.len-after-repeat-drop" (S29.follow_pending_length f2);
  let f3 = S29.make_follow () in
  S29.follow_drop_head f3 x;
  s29_pi "f4.len" (S29.follow_pending_length f3);
  s29_wait_state "f4.wait" f3;
  s29_pb "f4.enq-start" (S29.follow_enqueue f3 x);
  S29.follow_drop_head f3 x;
  s29_pb "f4.enq-after-drop-start" (S29.follow_enqueue f3 y);
  s29_p "f4.deq" (s29_ev_repr (S29.follow_dequeue f3));
  s29_p "f4.deq-empty" (s29_ev_repr (S29.follow_dequeue f3));
  s29_pb "f4.enq-after-empty" (S29.follow_enqueue f3 x);
  (* event payload shapes *)
  let fp = S29.make_follow () in
  let payloads =
    [ ("null", Json.Null, 0); ("bool", Json.Bool true, -1);
      ("num", Json.Number "1.50e3", max_int);
      ("arr", Json.Array [ Json.String "s"; Json.Number "2" ], min_int);
      ("obj", Json.Object [ ("k", Json.Bool false) ], 42);
      ("esc", Json.String "a\"b\\c\001\255", 7) ]
  in
  List.iter
    (fun (t, data, seq) ->
      ignore
        (S29.follow_enqueue fp
           { S29.ev_type = t; ev_data = data; ev_seq = seq }))
    payloads;
  List.iteri
    (fun i _ ->
      s29_p (Printf.sprintf "fp.deq%d" i)
        (s29_ev_repr (S29.follow_dequeue fp)))
    payloads;
  (* back_off / retry_due / reindex *)
  let f5 = S29.make_follow () in
  S29.reindex_result f5 ~message_ids:["m1"; "m2"; "m3"]
    ~unchecked:["m1"; "m3"];
  s29_pl "r1.unchecked" (S29.unchecked_ids f5);
  s29_pb "r1.due-neg" (S29.retry_due f5 ~now_ms:(-1));
  s29_pb "r1.due-0" (S29.retry_due f5 ~now_ms:0);
  S29.back_off f5 ~environment_ready:false ~unchecked_count:2 ~now_ms:1000;
  s29_pi "r1.retry-at-cold" f5.S29.retry_at;
  S29.back_off f5 ~environment_ready:true ~unchecked_count:0 ~now_ms:1000;
  s29_pi "r1.retry-at-zero" f5.S29.retry_at;
  S29.back_off f5 ~environment_ready:true ~unchecked_count:(-3) ~now_ms:1000;
  s29_pi "r1.retry-at-negcount" f5.S29.retry_at;
  S29.back_off f5 ~environment_ready:true ~unchecked_count:2 ~now_ms:1000;
  s29_pi "r1.retry-at" f5.S29.retry_at;
  s29_pb "r1.due-30999" (S29.retry_due f5 ~now_ms:30999);
  s29_pb "r1.due-31000" (S29.retry_due f5 ~now_ms:31000);
  S29.back_off f5 ~environment_ready:false ~unchecked_count:9 ~now_ms:999999;
  s29_pi "r1.retry-at-still" f5.S29.retry_at;
  S29.reindex_result f5 ~message_ids:["m3"; "m4"; "m4"; "m1"]
    ~unchecked:["m4"];
  s29_pl "r2.unchecked" (S29.unchecked_ids f5);
  S29.reindex_result f5 ~message_ids:["m9"; "m8"]
    ~unchecked:["m9"; "m8"; "m9"];
  s29_pl "r3.unchecked" (S29.unchecked_ids f5);
  S29.reindex_result f5 ~message_ids:[] ~unchecked:["zz"];
  s29_pl "r4.unchecked" (S29.unchecked_ids f5);
  S29.reindex_result f5 ~message_ids:["m8"; "m9"; "m4"] ~unchecked:[];
  s29_pl "r5.unchecked" (S29.unchecked_ids f5);
  s29_pb "r5.due-huge" (S29.retry_due f5 ~now_ms:max_int);
  let f6 = S29.make_follow () in
  S29.reindex_result f6 ~message_ids:["a"; "a"; "b"] ~unchecked:["a"; "b"];
  s29_pl "r6.unchecked" (S29.unchecked_ids f6);
  S29.reindex_result f6 ~message_ids:[""; "\255x"] ~unchecked:[""; "\255x"];
  s29_pl "r6.unchecked-esc" (S29.unchecked_ids f6);
  let f7 = S29.make_follow () in
  S29.reindex_result f7 ~message_ids:["a"] ~unchecked:["a"];
  S29.back_off f7 ~environment_ready:true ~unchecked_count:1 ~now_ms:max_int;
  s29_pi "r7.retry-at-wrap" f7.S29.retry_at;
  s29_pb "r7.due-max" (S29.retry_due f7 ~now_ms:max_int);
  s29_pb "r7.due-min" (S29.retry_due f7 ~now_ms:min_int);
  s29_pb "r7.due-0" (S29.retry_due f7 ~now_ms:0);
  S29.back_off f7 ~environment_ready:true ~unchecked_count:max_int
    ~now_ms:min_int;
  s29_pi "r7.retry-at-min" f7.S29.retry_at;
  (* catch_up / seq *)
  let f8 = S29.make_follow () in
  s29_pb "c1.none-latest-neg" (S29.catch_up_needed f8 ~latest:(-5));
  S29.set_follow_seq f8 10;
  s29_poi "c1.seq" (S29.follow_seq f8);
  s29_pb "c1.seq10-latest9" (S29.catch_up_needed f8 ~latest:9);
  s29_pb "c1.seq10-latest10" (S29.catch_up_needed f8 ~latest:10);
  s29_pb "c1.seq10-latest11" (S29.catch_up_needed f8 ~latest:11);
  S29.reindex_result f8 ~message_ids:["a"] ~unchecked:["a"];
  s29_pb "c2.seq10-latest9-unchecked" (S29.catch_up_needed f8 ~latest:9);
  s29_pb "c2.seq10-latest10-unchecked" (S29.catch_up_needed f8 ~latest:10);
  s29_pb "c2.seq10-latest11-unchecked" (S29.catch_up_needed f8 ~latest:11);
  S29.set_follow_seq f8 (-3);
  s29_poi "c3.seq" (S29.follow_seq f8);
  s29_pb "c3.seq-neg-latest-neg4" (S29.catch_up_needed f8 ~latest:(-4));
  S29.set_follow_seq f8 max_int;
  s29_pb "c4.seq-max-latest-max" (S29.catch_up_needed f8 ~latest:max_int);
  S29.set_follow_seq f8 min_int;
  s29_pb "c4.seq-min-latest-min" (S29.catch_up_needed f8 ~latest:min_int);
  (* race guard *)
  let g = S29.make_guard () in
  s29_pi "g0.gen" (S29.guard_generation g);
  s29_pb "g0.leading" (S29.guard_leading g);
  s29_pb "g0.may0" (S29.may_run g 0);
  s29_pb "g0.may-neg" (S29.may_run g (-1));
  let gen1 = S29.promote g in
  s29_pi "g1.gen" gen1;
  s29_pb "g1.leading" (S29.guard_leading g);
  s29_pb "g1.may-gen1" (S29.may_run g gen1);
  s29_pb "g1.may-0" (S29.may_run g 0);
  let gen2 = S29.promote g in
  s29_pi "g2.gen-repromote" gen2;
  s29_pb "g2.may-gen1" (S29.may_run g gen1);
  s29_pb "g2.may-gen2" (S29.may_run g gen2);
  S29.demote g;
  s29_pi "g3.gen" (S29.guard_generation g);
  s29_pb "g3.leading" (S29.guard_leading g);
  s29_pb "g3.may-gen3" (S29.may_run g 3);
  S29.demote g;
  s29_pi "g4.gen-redemote" (S29.guard_generation g);
  let gen5 = S29.promote g in
  s29_pi "g5.gen" gen5;
  s29_pb "g5.may" (S29.may_run g gen5);
  (* stats sql *)
  s29_p "sql0" (S29.stats_main_sql ~from_ms:0L ~to_ms:1000L);
  s29_p "sql-neg" (S29.stats_main_sql ~from_ms:(-5L) ~to_ms:(-1L));
  s29_p "sql-max"
    (S29.stats_main_sql ~from_ms:Int64.min_int ~to_ms:Int64.max_int);
  s29_p "sql-reversed" (S29.stats_main_sql ~from_ms:1000L ~to_ms:0L);
  (* static assets *)
  s29_pl "prefixes" S29.static_asset_prefixes;
  s29_pl "files" S29.static_asset_files;
  List.iteri
    (fun i k ->
      s29_pb (Printf.sprintf "prefix%02d" i) (S29.is_static_asset_path k);
      s29_pb (Printf.sprintf "prefix-web%02d" i)
        (S29.is_web_asset ("/" ^ k));
      s29_pb (Printf.sprintf "prefix-x%02d" i)
        (S29.is_static_asset_path (k ^ "x")))
    S29.static_asset_prefixes;
  List.iteri
    (fun i k ->
      s29_pb (Printf.sprintf "file%02d" i) (S29.is_static_asset_path k);
      s29_pb (Printf.sprintf "file-web%02d" i) (S29.is_web_asset ("/" ^ k));
      s29_pb (Printf.sprintf "file-x%02d" i)
        (S29.is_static_asset_path (k ^ "x")))
    S29.static_asset_files;
  List.iteri
    (fun i k ->
      s29_pb (Printf.sprintf "static%02d" i) (S29.is_static_asset_path k))
    __STATIC__;
  List.iteri
    (fun i k -> s29_pb (Printf.sprintf "web%02d" i) (S29.is_web_asset k))
    __WEB__;
  List.iteri
    (fun i k ->
      s29_p (Printf.sprintf "ct%02d" i) (S29.asset_content_type k))
    __CT__;
  s29_p "csp0" (S29.web_csp ());
  s29_p "csp-empty" (S29.web_csp ~hash:"" ());
  s29_p "csp-hash" (S29.web_csp ~hash:"abc+/=" ());
  s29_p "csp-space" (S29.web_csp ~hash:" " ());
  s29_p "csp-quote" (S29.web_csp ~hash:"a'b" ());
  s29_p "csp-esc" (S29.web_csp ~hash:"\255\001" ());
  List.iteri
    (fun i h ->
      s29_po (Printf.sprintf "tp%02d" i) (S29.theme_preload_script h))
    __TP__;
  List.iteri
    (fun i (digest, brotli) ->
      let label = Printf.sprintf "etag%02d" i in
      match
        (try Ok (S29.web_etag ~digest_hex:digest ~brotli)
         with Failure m -> Error m)
      with
      | Ok s -> s29_p label s
      | Error m -> s29_p label ("<err>" ^ m))
    __ETAG__;
  List.iteri
    (fun i (h, e) ->
      s29_pb (Printf.sprintf "inm%02d" i) (S29.if_none_match_matches h e))
    __INM__;
  List.iteri
    (fun i h ->
      s29_pb (Printf.sprintf "br%02d" i) (S29.accepts_brotli h))
    __BR__
'''

rattle = r'''// Slice 29 differential driver (Rattle side): server9.
// Scenario-for-scenario mirror of
// slice29_server9_oracle.inc (probe scenarios plus
// supplements). Generated by gen_inc.py from shared
// tables. Expects the driver root to declare
// pub mod json; pub mod server9; Helpers are
// s29_-prefixed. Hex output for non-ASCII bytes.

use crate::json::Json;
use crate::server9::{Follow, FollowEvent, FollowWaitStep};

fn s29_hex(s: &[u8]) -> String {
    let mut out = String::new();
    for c in s {
        out.push_str(&format!("{:02x}", c));
    }
    out
}

fn s29_p(label: &str, s: &[u8]) {
    println!("{} {}", label, s29_hex(s));
}
fn s29_pi(label: &str, i: i64) {
    println!("{} {}", label, i);
}
fn s29_pb(label: &str, b: bool) {
    println!("{} {}", label, b);
}
fn s29_pl(label: &str, xs: &[Vec<u8>]) {
    let mut joined: Vec<u8> = Vec::new();
    for (i, x) in xs.iter().enumerate() {
        if i > 0 {
            joined.push(b'|');
        }
        joined.extend_from_slice(x);
    }
    s29_p(label, &joined);
}
fn s29_po(label: &str, value: Option<Vec<u8>>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(s) => s29_p(label, &s),
    }
}
fn s29_poi(label: &str, value: Option<i64>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(i) => s29_pi(label, i),
    }
}

fn s29_ev(t: &[u8], seq: i64) -> FollowEvent {
    server9::make_follow_event(
        t.to_vec(),
        Json::String(t.to_vec()),
        seq,
    )
}

fn s29_ev_repr(event: &Option<FollowEvent>) -> Vec<u8> {
    match event {
        None => b"<none>".to_vec(),
        Some(e) => {
            let mut out = e.ev_type.clone();
            out.push(b':');
            out.extend_from_slice(e.ev_seq.to_string().as_bytes());
            out.push(b':');
            out.extend_from_slice(&crate::json::to_string(&e.ev_data));
            out
        }
    }
}

fn s29_wait_state(label: &str, follow: &Follow) {
    match server9::follow_wait_idle_step(follow) {
        FollowWaitStep::Idle => s29_p(label, b"idle"),
        FollowWaitStep::Waiting => s29_p(label, b"waiting"),
    }
}

fn slice29_server9_run() {
    s29_pi("retry-after", server9::RETRY_AFTER_MS);
    let mut f = server9::make_follow();
    s29_pi("f0.len", server9::follow_pending_length(&f));
    s29_p("f0.peek", &s29_ev_repr(&server9::follow_peek(&f)));
    s29_p("f0.deq", &s29_ev_repr(&server9::follow_dequeue(&mut f)));
    s29_poi("f0.seq", server9::follow_seq(&f));
    s29_pl("f0.unchecked", &server9::unchecked_ids(&f));
    s29_pb("f0.draining", server9::follow_draining(&f));
    s29_pi("f0.retry-at", server9::follow_retry_at(&f));
    s29_wait_state("f0.wait", &f);
    s29_pb("f0.retry-due-0", server9::retry_due(&f, 0));
    s29_pb("f0.catchup-0", server9::catch_up_needed(&f, 0));
    let a = s29_ev(b"a", 1);
    let b = s29_ev(b"b", 2);
    let c = s29_ev(b"c", 3);
    s29_pb("f1.enq-a-start", server9::follow_enqueue(&mut f, a.clone()));
    s29_pb("f1.enq-b-start", server9::follow_enqueue(&mut f, b.clone()));
    s29_pi("f1.len", server9::follow_pending_length(&f));
    s29_p("f1.peek", &s29_ev_repr(&server9::follow_peek(&f)));
    s29_pb(
        "f1.peek-same",
        match server9::follow_peek(&f) {
            Some(e) => server9::same_follow_event(&e, &a),
            None => false,
        },
    );
    s29_pi("f1.len-after-peek", server9::follow_pending_length(&f));
    s29_wait_state("f1.wait", &f);
    s29_p("f1.deq1", &s29_ev_repr(&server9::follow_dequeue(&mut f)));
    s29_pb("f1.enq-c-start", server9::follow_enqueue(&mut f, c.clone()));
    s29_p("f1.deq2", &s29_ev_repr(&server9::follow_dequeue(&mut f)));
    s29_p("f1.deq3", &s29_ev_repr(&server9::follow_dequeue(&mut f)));
    s29_wait_state("f1.wait-draining-empty", &f);
    s29_p("f1.deq-empty", &s29_ev_repr(&server9::follow_dequeue(&mut f)));
    s29_wait_state("f1.wait-after-empty-deq", &f);
    s29_pb("f1.enq-again-start", server9::follow_enqueue(&mut f, a.clone()));
    let d = s29_ev(b"d", 4);
    s29_pb("f2.enq-d-start", server9::follow_enqueue(&mut f, d.clone()));
    server9::follow_clear(&mut f);
    s29_pi("f2.len-after-clear", server9::follow_pending_length(&f));
    s29_pb("f2.draining-after-clear", server9::follow_draining(&f));
    s29_wait_state("f2.wait-after-clear", &f);
    s29_pb(
        "f2.enq-after-clear-start",
        server9::follow_enqueue(&mut f, d.clone()),
    );
    s29_p("f2.deq", &s29_ev_repr(&server9::follow_dequeue(&mut f)));
    s29_p("f2.deq-empty", &s29_ev_repr(&server9::follow_dequeue(&mut f)));
    s29_pb(
        "f2.enq-after-empty-deq",
        server9::follow_enqueue(&mut f, d.clone()),
    );
    let _ = server9::follow_dequeue(&mut f);
    let _ = server9::follow_dequeue(&mut f);
    // FIFO order + identity through dequeue
    let mut fq = server9::make_follow();
    let evs: Vec<FollowEvent> = [5i64, 4, 3, 2, 1]
        .iter()
        .map(|i| {
            s29_ev(format!("e{}", i).as_bytes(), *i)
        })
        .collect();
    for (i, e) in evs.iter().enumerate() {
        s29_pb(
            &format!("fq.enq{}", i),
            server9::follow_enqueue(&mut fq, e.clone()),
        );
    }
    for (i, e) in evs.iter().enumerate() {
        let got = server9::follow_dequeue(&mut fq);
        s29_p(&format!("fq.deq{}", i), &s29_ev_repr(&got));
        s29_pb(
            &format!("fq.same{}", i),
            match &got {
                Some(g) => server9::same_follow_event(g, e),
                None => false,
            },
        );
    }
    // drop_head physical identity
    let mut f2 = server9::make_follow();
    let x = s29_ev(b"x", 10);
    let y = s29_ev(b"y", 11);
    let x_twin = s29_ev(b"x", 10);
    let _ = server9::follow_enqueue(&mut f2, x.clone());
    let _ = server9::follow_enqueue(&mut f2, y.clone());
    server9::follow_drop_head(&mut f2, &x_twin);
    s29_pi("f3.len-after-twin-drop", server9::follow_pending_length(&f2));
    s29_p("f3.peek-after-twin", &s29_ev_repr(&server9::follow_peek(&f2)));
    server9::follow_drop_head(&mut f2, &y);
    s29_pi(
        "f3.len-after-nonhead-drop",
        server9::follow_pending_length(&f2),
    );
    server9::follow_drop_head(&mut f2, &x);
    s29_pi("f3.len-after-head-drop", server9::follow_pending_length(&f2));
    s29_pb("f3.draining-after-drop", server9::follow_draining(&f2));
    s29_p("f3.peek", &s29_ev_repr(&server9::follow_peek(&f2)));
    server9::follow_drop_head(&mut f2, &x);
    s29_pi(
        "f3.len-after-repeat-drop",
        server9::follow_pending_length(&f2),
    );
    let mut f3 = server9::make_follow();
    server9::follow_drop_head(&mut f3, &x);
    s29_pi("f4.len", server9::follow_pending_length(&f3));
    s29_wait_state("f4.wait", &f3);
    s29_pb("f4.enq-start", server9::follow_enqueue(&mut f3, x.clone()));
    server9::follow_drop_head(&mut f3, &x);
    s29_pb(
        "f4.enq-after-drop-start",
        server9::follow_enqueue(&mut f3, y.clone()),
    );
    s29_p("f4.deq", &s29_ev_repr(&server9::follow_dequeue(&mut f3)));
    s29_p("f4.deq-empty", &s29_ev_repr(&server9::follow_dequeue(&mut f3)));
    s29_pb(
        "f4.enq-after-empty",
        server9::follow_enqueue(&mut f3, x.clone()),
    );
    // event payload shapes
    let mut fp = server9::make_follow();
    let payloads: Vec<(&[u8], Json, i64)> = vec![
        (b"null", Json::Null, 0),
        (b"bool", Json::Bool(true), -1),
        (b"num", Json::Number(b"1.50e3".to_vec()), i64::MAX >> 1),
        (
            b"arr",
            Json::Array(vec![
                Json::String(b"s".to_vec()),
                Json::Number(b"2".to_vec()),
            ]),
            i64::MIN >> 1,
        ),
        (
            b"obj",
            Json::Object(vec![(b"k".to_vec(), Json::Bool(false))]),
            42,
        ),
        (b"esc", Json::String(b"a\"b\\c\x01\xff".to_vec()), 7),
    ];
    for (t, data, seq) in &payloads {
        let _ = server9::follow_enqueue(
            &mut fp,
            server9::make_follow_event(t.to_vec(), data.clone(), *seq),
        );
    }
    for i in 0..payloads.len() {
        s29_p(
            &format!("fp.deq{}", i),
            &s29_ev_repr(&server9::follow_dequeue(&mut fp)),
        );
    }
    // back_off / retry_due / reindex
    let ids = |xs: &[&[u8]]| -> Vec<Vec<u8>> {
        xs.iter().map(|x| x.to_vec()).collect()
    };
    let mut f5 = server9::make_follow();
    server9::reindex_result(
        &mut f5,
        &ids(&[b"m1", b"m2", b"m3"]),
        &ids(&[b"m1", b"m3"]),
    );
    s29_pl("r1.unchecked", &server9::unchecked_ids(&f5));
    s29_pb("r1.due-neg", server9::retry_due(&f5, -1));
    s29_pb("r1.due-0", server9::retry_due(&f5, 0));
    server9::back_off(&mut f5, false, 2, 1000);
    s29_pi("r1.retry-at-cold", server9::follow_retry_at(&f5));
    server9::back_off(&mut f5, true, 0, 1000);
    s29_pi("r1.retry-at-zero", server9::follow_retry_at(&f5));
    server9::back_off(&mut f5, true, -3, 1000);
    s29_pi("r1.retry-at-negcount", server9::follow_retry_at(&f5));
    server9::back_off(&mut f5, true, 2, 1000);
    s29_pi("r1.retry-at", server9::follow_retry_at(&f5));
    s29_pb("r1.due-30999", server9::retry_due(&f5, 30999));
    s29_pb("r1.due-31000", server9::retry_due(&f5, 31000));
    server9::back_off(&mut f5, false, 9, 999999);
    s29_pi("r1.retry-at-still", server9::follow_retry_at(&f5));
    server9::reindex_result(
        &mut f5,
        &ids(&[b"m3", b"m4", b"m4", b"m1"]),
        &ids(&[b"m4"]),
    );
    s29_pl("r2.unchecked", &server9::unchecked_ids(&f5));
    server9::reindex_result(
        &mut f5,
        &ids(&[b"m9", b"m8"]),
        &ids(&[b"m9", b"m8", b"m9"]),
    );
    s29_pl("r3.unchecked", &server9::unchecked_ids(&f5));
    server9::reindex_result(&mut f5, &ids(&[]), &ids(&[b"zz"]));
    s29_pl("r4.unchecked", &server9::unchecked_ids(&f5));
    server9::reindex_result(
        &mut f5,
        &ids(&[b"m8", b"m9", b"m4"]),
        &ids(&[]),
    );
    s29_pl("r5.unchecked", &server9::unchecked_ids(&f5));
    s29_pb("r5.due-huge", server9::retry_due(&f5, i64::MAX >> 1));
    let mut f6 = server9::make_follow();
    server9::reindex_result(
        &mut f6,
        &ids(&[b"a", b"a", b"b"]),
        &ids(&[b"a", b"b"]),
    );
    s29_pl("r6.unchecked", &server9::unchecked_ids(&f6));
    server9::reindex_result(
        &mut f6,
        &ids(&[b"", b"\xffx"]),
        &ids(&[b"", b"\xffx"]),
    );
    s29_pl("r6.unchecked-esc", &server9::unchecked_ids(&f6));
    let mut f7 = server9::make_follow();
    server9::reindex_result(&mut f7, &ids(&[b"a"]), &ids(&[b"a"]));
    server9::back_off(&mut f7, true, 1, i64::MAX >> 1);
    s29_pi("r7.retry-at-wrap", server9::follow_retry_at(&f7));
    s29_pb("r7.due-max", server9::retry_due(&f7, i64::MAX >> 1));
    s29_pb("r7.due-min", server9::retry_due(&f7, i64::MIN >> 1));
    s29_pb("r7.due-0", server9::retry_due(&f7, 0));
    server9::back_off(&mut f7, true, i64::MAX >> 1, i64::MIN >> 1);
    s29_pi("r7.retry-at-min", server9::follow_retry_at(&f7));
    // catch_up / seq
    let mut f8 = server9::make_follow();
    s29_pb("c1.none-latest-neg", server9::catch_up_needed(&f8, -5));
    server9::set_follow_seq(&mut f8, 10);
    s29_poi("c1.seq", server9::follow_seq(&f8));
    s29_pb("c1.seq10-latest9", server9::catch_up_needed(&f8, 9));
    s29_pb("c1.seq10-latest10", server9::catch_up_needed(&f8, 10));
    s29_pb("c1.seq10-latest11", server9::catch_up_needed(&f8, 11));
    server9::reindex_result(&mut f8, &ids(&[b"a"]), &ids(&[b"a"]));
    s29_pb(
        "c2.seq10-latest9-unchecked",
        server9::catch_up_needed(&f8, 9),
    );
    s29_pb(
        "c2.seq10-latest10-unchecked",
        server9::catch_up_needed(&f8, 10),
    );
    s29_pb(
        "c2.seq10-latest11-unchecked",
        server9::catch_up_needed(&f8, 11),
    );
    server9::set_follow_seq(&mut f8, -3);
    s29_poi("c3.seq", server9::follow_seq(&f8));
    s29_pb(
        "c3.seq-neg-latest-neg4",
        server9::catch_up_needed(&f8, -4),
    );
    server9::set_follow_seq(&mut f8, i64::MAX >> 1);
    s29_pb(
        "c4.seq-max-latest-max",
        server9::catch_up_needed(&f8, i64::MAX >> 1),
    );
    server9::set_follow_seq(&mut f8, i64::MIN >> 1);
    s29_pb(
        "c4.seq-min-latest-min",
        server9::catch_up_needed(&f8, i64::MIN >> 1),
    );
    // race guard
    let mut g = server9::make_guard();
    s29_pi("g0.gen", server9::guard_generation(&g));
    s29_pb("g0.leading", server9::guard_leading(&g));
    s29_pb("g0.may0", server9::may_run(&g, 0));
    s29_pb("g0.may-neg", server9::may_run(&g, -1));
    let gen1 = server9::promote(&mut g);
    s29_pi("g1.gen", gen1);
    s29_pb("g1.leading", server9::guard_leading(&g));
    s29_pb("g1.may-gen1", server9::may_run(&g, gen1));
    s29_pb("g1.may-0", server9::may_run(&g, 0));
    let gen2 = server9::promote(&mut g);
    s29_pi("g2.gen-repromote", gen2);
    s29_pb("g2.may-gen1", server9::may_run(&g, gen1));
    s29_pb("g2.may-gen2", server9::may_run(&g, gen2));
    server9::demote(&mut g);
    s29_pi("g3.gen", server9::guard_generation(&g));
    s29_pb("g3.leading", server9::guard_leading(&g));
    s29_pb("g3.may-gen3", server9::may_run(&g, 3));
    server9::demote(&mut g);
    s29_pi("g4.gen-redemote", server9::guard_generation(&g));
    let gen5 = server9::promote(&mut g);
    s29_pi("g5.gen", gen5);
    s29_pb("g5.may", server9::may_run(&g, gen5));
    // stats sql
    s29_p("sql0", &server9::stats_main_sql(0, 1000));
    s29_p("sql-neg", &server9::stats_main_sql(-5, -1));
    s29_p("sql-max", &server9::stats_main_sql(i64::MIN, i64::MAX));
    s29_p("sql-reversed", &server9::stats_main_sql(1000, 0));
    // static assets
    s29_pl(
        "prefixes",
        &server9::STATIC_ASSET_PREFIXES
            .iter()
            .map(|x| x.to_vec())
            .collect::<Vec<Vec<u8>>>(),
    );
    s29_pl(
        "files",
        &server9::STATIC_ASSET_FILES
            .iter()
            .map(|x| x.to_vec())
            .collect::<Vec<Vec<u8>>>(),
    );
    for (i, k) in server9::STATIC_ASSET_PREFIXES.iter().enumerate() {
        s29_pb(
            &format!("prefix{:02}", i),
            server9::is_static_asset_path(k),
        );
        let mut web = b"/".to_vec();
        web.extend_from_slice(k);
        s29_pb(
            &format!("prefix-web{:02}", i),
            server9::is_web_asset(&web),
        );
        let mut kx = k.to_vec();
        kx.push(b'x');
        s29_pb(
            &format!("prefix-x{:02}", i),
            server9::is_static_asset_path(&kx),
        );
    }
    for (i, k) in server9::STATIC_ASSET_FILES.iter().enumerate() {
        s29_pb(
            &format!("file{:02}", i),
            server9::is_static_asset_path(k),
        );
        let mut web = b"/".to_vec();
        web.extend_from_slice(k);
        s29_pb(
            &format!("file-web{:02}", i),
            server9::is_web_asset(&web),
        );
        let mut kx = k.to_vec();
        kx.push(b'x');
        s29_pb(
            &format!("file-x{:02}", i),
            server9::is_static_asset_path(&kx),
        );
    }
    let static_table = __STATIC__;
    for i in 0..static_table.len() {
        s29_pb(
            &format!("static{:02}", i),
            server9::is_static_asset_path(static_table[i]),
        );
    }
    let web_table = __WEB__;
    for i in 0..web_table.len() {
        s29_pb(
            &format!("web{:02}", i),
            server9::is_web_asset(web_table[i]),
        );
    }
    let ct_table = __CT__;
    for i in 0..ct_table.len() {
        s29_p(
            &format!("ct{:02}", i),
            &server9::asset_content_type(ct_table[i]),
        );
    }
    s29_p("csp0", &server9::web_csp(b""));
    s29_p("csp-empty", &server9::web_csp(b""));
    s29_p("csp-hash", &server9::web_csp(b"abc+/="));
    s29_p("csp-space", &server9::web_csp(b" "));
    s29_p("csp-quote", &server9::web_csp(b"a'b"));
    s29_p("csp-esc", &server9::web_csp(b"\xff\x01"));
    let tp_table = __TP__;
    for i in 0..tp_table.len() {
        s29_po(
            &format!("tp{:02}", i),
            server9::theme_preload_script(tp_table[i]),
        );
    }
    let etag_table = __ETAG__;
    for i in 0..etag_table.len() {
        let (digest, brotli) = etag_table[i];
        let label = format!("etag{:02}", i);
        match server9::web_etag(digest, brotli) {
            Ok(s) => s29_p(&label, &s),
            Err(m) => {
                let mut out = b"<err>".to_vec();
                out.extend_from_slice(&m);
                s29_p(&label, &out);
            }
        }
    }
    let inm_table = __INM__;
    for i in 0..inm_table.len() {
        let (h, e) = inm_table[i];
        s29_pb(
            &format!("inm{:02}", i),
            server9::if_none_match_matches(h, e),
        );
    }
    let br_table = __BR__;
    for i in 0..br_table.len() {
        s29_pb(
            &format!("br{:02}", i),
            server9::accepts_brotli(br_table[i]),
        );
    }
}
'''

def ocaml_etag():
    items = []
    for digest, brotli in ETAG:
        items.append("(%s, %s)" % (ocaml_str(digest),
                                   "true" if brotli else "false"))
    return "[ " + "; ".join(items) + " ]"

def rust_etag():
    items = []
    for digest, brotli in ETAG:
        items.append("(%s as &[u8], %s)" % (rust_str(digest),
                                   "true" if brotli else "false"))
    return "&[" + ", ".join(items) + "]"

def ocaml_inm():
    items = []
    for h, e in INM:
        hh = "None" if h is None else "Some " + ocaml_str(h)
        items.append("(%s, %s)" % (hh, ocaml_str(e)))
    return "[ " + "; ".join(items) + " ]"

def rust_inm():
    items = []
    for h, e in INM:
        hh = "None" if h is None else "Some(" + rust_str(h) + " as &[u8])"
        items.append("(%s, %s as &[u8])" % (hh, rust_str(e)))
    return "&[" + ", ".join(items) + "]"

def ocaml_br():
    items = ["None" if h is None else "Some " + ocaml_str(h) for h in BR]
    return "[ " + "; ".join(items) + " ]"

def rust_br():
    items = ["None" if h is None else "Some(" + rust_str(h) + " as &[u8])"
             for h in BR]
    return "&[" + ", ".join(items) + "]"

oracle = (oracle.replace("__STATIC__", ocaml_list(STATIC))
          .replace("__WEB__", ocaml_list(WEB))
          .replace("__CT__", ocaml_list(CT))
          .replace("__TP__", ocaml_list(TP))
          .replace("__ETAG__", ocaml_etag())
          .replace("__INM__", ocaml_inm())
          .replace("__BR__", ocaml_br()))
rattle = (rattle.replace("__STATIC__", rust_list(STATIC))
          .replace("__WEB__", rust_list(WEB))
          .replace("__CT__", rust_list(CT))
          .replace("__TP__", rust_list(TP))
          .replace("__ETAG__", rust_etag())
          .replace("__INM__", rust_inm())
          .replace("__BR__", rust_br()))

(here / "slice29_server9_oracle.inc").write_text(oracle)
(here / "slice29_server9_rattle.inc").write_text(rattle)
print("generated inc pair")
