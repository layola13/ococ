(* Probe: pin server9 oracle semantics (slice29).
   Compile beside verbatim json.ml/server9.ml:
   ocamlc -w -a -thread unix.cma threads.cma json.ml
     server9.ml probe_server9.ml -o probe_server9 *)
module S = Server9

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let pl l xs = p l (String.concat "|" xs)
let po l = function None -> p l "<none>" | Some s -> p l s
let poi l = function None -> p l "<none>" | Some i -> pi l i

let ev t seq = { S.ev_type = t; ev_data = Json.String t; ev_seq = seq }
let ev_repr = function
  | None -> "<none>"
  | Some e -> e.S.ev_type ^ ":" ^ string_of_int e.S.ev_seq ^ ":"
              ^ Json.to_string e.S.ev_data

let () =
  pi "retry-after" S.retry_after_ms;
  (* follow queue basics *)
  let f = S.make_follow () in
  pi "f0.len" (S.follow_pending_length f);
  p "f0.peek" (ev_repr (S.follow_peek f));
  p "f0.deq" (ev_repr (S.follow_dequeue f));
  poi "f0.seq" (S.follow_seq f);
  pl "f0.unchecked" (S.unchecked_ids f);
  pb "f0.retry-due-0" (S.retry_due f ~now_ms:0);
  pb "f0.catchup-0" (S.catch_up_needed f ~latest:0);
  let a = ev "a" 1 and b = ev "b" 2 and c = ev "c" 3 in
  pb "f1.enq-a-start" (S.follow_enqueue f a);
  pb "f1.enq-b-start" (S.follow_enqueue f b);
  pi "f1.len" (S.follow_pending_length f);
  p "f1.peek" (ev_repr (S.follow_peek f));
  pi "f1.len-after-peek" (S.follow_pending_length f);
  p "f1.deq1" (ev_repr (S.follow_dequeue f));
  pb "f1.enq-c-start" (S.follow_enqueue f c);
  p "f1.deq2" (ev_repr (S.follow_dequeue f));
  p "f1.deq3" (ev_repr (S.follow_dequeue f));
  p "f1.deq-empty" (ev_repr (S.follow_dequeue f));
  pb "f1.enq-again-start" (S.follow_enqueue f a);
  (* clear does not clear draining *)
  let d = ev "d" 4 in
  pb "f2.enq-d-start" (S.follow_enqueue f d);
  S.follow_clear f;
  pi "f2.len-after-clear" (S.follow_pending_length f);
  pb "f2.enq-after-clear-start" (S.follow_enqueue f d);
  p "f2.deq" (ev_repr (S.follow_dequeue f));
  p "f2.deq-empty" (ev_repr (S.follow_dequeue f));
  pb "f2.enq-after-empty-deq" (S.follow_enqueue f d);
  ignore (S.follow_dequeue f);
  ignore (S.follow_dequeue f);
  (* drop_head physical identity *)
  let f2 = S.make_follow () in
  let x = ev "x" 10 and y = ev "y" 11 in
  let x_twin = ev "x" 10 in
  ignore (S.follow_enqueue f2 x);
  ignore (S.follow_enqueue f2 y);
  S.follow_drop_head f2 x_twin;
  pi "f3.len-after-twin-drop" (S.follow_pending_length f2);
  p "f3.peek-after-twin" (ev_repr (S.follow_peek f2));
  S.follow_drop_head f2 y;
  pi "f3.len-after-nonhead-drop" (S.follow_pending_length f2);
  S.follow_drop_head f2 x;
  pi "f3.len-after-head-drop" (S.follow_pending_length f2);
  p "f3.peek" (ev_repr (S.follow_peek f2));
  S.follow_drop_head f2 x;
  pi "f3.len-after-repeat-drop" (S.follow_pending_length f2);
  (* drop_head on empty; dequeue-empty clears draining even
     when drop/clear left it set *)
  let f3 = S.make_follow () in
  S.follow_drop_head f3 x;
  pi "f4.len" (S.follow_pending_length f3);
  pb "f4.enq-start" (S.follow_enqueue f3 x);
  S.follow_drop_head f3 x;
  pb "f4.enq-after-drop-start" (S.follow_enqueue f3 y);
  p "f4.deq" (ev_repr (S.follow_dequeue f3));
  p "f4.deq-empty" (ev_repr (S.follow_dequeue f3));
  pb "f4.enq-after-empty" (S.follow_enqueue f3 x);
  (* wait_idle: returns at once when idle; with a worker
     thread draining after a delay, blocks until dequeue
     on empty clears draining (clear alone is not enough
     is shown by f2 draining behaviour above). *)
  let f4 = S.make_follow () in
  S.follow_wait_idle f4;
  p "f5.wait-idle-empty" "returned";
  ignore (S.follow_enqueue f4 x);
  let waiter_done = ref false in
  let th = Thread.create (fun () ->
    S.follow_wait_idle f4; waiter_done := true) () in
  Thread.delay 0.05;
  pb "f5.waiter-blocked-while-draining" (not !waiter_done);
  ignore (S.follow_dequeue f4);
  Thread.delay 0.05;
  pb "f5.waiter-still-blocked-after-deq-nonempty-clear"
    (not !waiter_done);
  ignore (S.follow_dequeue f4);
  Thread.join th;
  pb "f5.waiter-done-after-empty-deq" !waiter_done;
  (* back_off / retry_due / reindex *)
  let f5 = S.make_follow () in
  S.reindex_result f5 ~message_ids:["m1"; "m2"; "m3"] ~unchecked:["m1"; "m3"];
  pl "r1.unchecked" (S.unchecked_ids f5);
  pb "r1.due-neg" (S.retry_due f5 ~now_ms:(-1));
  pb "r1.due-0" (S.retry_due f5 ~now_ms:0);
  S.back_off f5 ~environment_ready:false ~unchecked_count:2 ~now_ms:1000;
  pb "r1.due-after-cold-backoff" (S.retry_due f5 ~now_ms:1000);
  S.back_off f5 ~environment_ready:true ~unchecked_count:0 ~now_ms:1000;
  pb "r1.due-after-zero-count-backoff" (S.retry_due f5 ~now_ms:1000);
  S.back_off f5 ~environment_ready:true ~unchecked_count:2 ~now_ms:1000;
  pb "r1.due-30999" (S.retry_due f5 ~now_ms:30999);
  pb "r1.due-31000" (S.retry_due f5 ~now_ms:31000);
  S.back_off f5 ~environment_ready:false ~unchecked_count:9 ~now_ms:999999;
  pb "r1.due-still-31000" (S.retry_due f5 ~now_ms:31000);
  (* reindex order/dups/removal *)
  S.reindex_result f5 ~message_ids:["m3"; "m4"; "m4"; "m1"] ~unchecked:["m4"];
  pl "r2.unchecked" (S.unchecked_ids f5);
  S.reindex_result f5 ~message_ids:["m9"; "m8"] ~unchecked:["m9"; "m8"; "m9"];
  pl "r3.unchecked" (S.unchecked_ids f5);
  S.reindex_result f5 ~message_ids:[] ~unchecked:["zz"];
  pl "r4.unchecked" (S.unchecked_ids f5);
  S.reindex_result f5 ~message_ids:["m8"; "m9"; "m4"] ~unchecked:[];
  pl "r5.unchecked" (S.unchecked_ids f5);
  pb "r5.due-huge" (S.retry_due f5 ~now_ms:max_int);
  (* duplicate ids already in unchecked via direct re-add *)
  let f6 = S.make_follow () in
  S.reindex_result f6 ~message_ids:["a"; "a"; "b"] ~unchecked:["a"; "b"];
  pl "r6.unchecked" (S.unchecked_ids f6);
  (* back_off wrap at max_int *)
  let f7 = S.make_follow () in
  S.reindex_result f7 ~message_ids:["a"] ~unchecked:["a"];
  S.back_off f7 ~environment_ready:true ~unchecked_count:1 ~now_ms:max_int;
  pb "r7.due-max" (S.retry_due f7 ~now_ms:max_int);
  pb "r7.due-min" (S.retry_due f7 ~now_ms:min_int);
  pb "r7.due-0" (S.retry_due f7 ~now_ms:0);
  (* catch_up / seq *)
  let f8 = S.make_follow () in
  pb "c1.none-latest-neg" (S.catch_up_needed f8 ~latest:(-5));
  S.set_follow_seq f8 10;
  poi "c1.seq" (S.follow_seq f8);
  pb "c1.seq10-latest9-unchecked-empty" (S.catch_up_needed f8 ~latest:9);
  pb "c1.seq10-latest10" (S.catch_up_needed f8 ~latest:10);
  pb "c1.seq10-latest11" (S.catch_up_needed f8 ~latest:11);
  S.reindex_result f8 ~message_ids:["a"] ~unchecked:["a"];
  pb "c2.seq10-latest9-unchecked" (S.catch_up_needed f8 ~latest:9);
  pb "c2.seq10-latest10-unchecked" (S.catch_up_needed f8 ~latest:10);
  pb "c2.seq10-latest11-unchecked" (S.catch_up_needed f8 ~latest:11);
  S.set_follow_seq f8 (-3);
  poi "c3.seq" (S.follow_seq f8);
  pb "c3.seq-neg-latest-neg4" (S.catch_up_needed f8 ~latest:(-4));
  (* race guard *)
  let g = S.make_guard () in
  pi "g0.gen" (S.guard_generation g);
  pb "g0.leading" (S.guard_leading g);
  pb "g0.may0" (S.may_run g 0);
  let gen1 = S.promote g in
  pi "g1.gen" gen1;
  pb "g1.leading" (S.guard_leading g);
  pb "g1.may-gen1" (S.may_run g gen1);
  pb "g1.may-0" (S.may_run g 0);
  let gen2 = S.promote g in
  pi "g2.gen-repromote" gen2;
  pb "g2.may-gen1" (S.may_run g gen1);
  pb "g2.may-gen2" (S.may_run g gen2);
  S.demote g;
  pi "g3.gen" (S.guard_generation g);
  pb "g3.leading" (S.guard_leading g);
  pb "g3.may-gen3" (S.may_run g 3);
  S.demote g;
  pi "g4.gen-redemote" (S.guard_generation g);
  let gen5 = S.promote g in
  pi "g5.gen" gen5;
  pb "g5.may" (S.may_run g gen5);
  (* stats sql *)
  p "sql0" (S.stats_main_sql ~from_ms:0L ~to_ms:1000L);
  p "sql-neg" (S.stats_main_sql ~from_ms:(-5L) ~to_ms:(-1L));
  p "sql-max" (S.stats_main_sql ~from_ms:Int64.min_int ~to_ms:Int64.max_int);
  (* static assets *)
  pl "prefixes" S.static_asset_prefixes;
  pl "files" S.static_asset_files;
  List.iteri (fun i k ->
    pb (Printf.sprintf "static%02d" i) (S.is_static_asset_path k))
    [ ""; "assets/"; "assets"; "assetsx/"; "xassets/"; "assets/a.js";
      "ASSETS/a"; "LICENSE"; "LICENSE/x"; "license"; "app.js";
      "app.js "; " app.js"; "favicon.ico"; "themes.json";
      "fonts/"; "spell/"; "spelling/"; "i18n/en.json"; "math/";
      "_assets/x"; "snippets"; "sounds/a.mp3"; "icons";
      "manifest.webmanifest"; "sw.js"; "warm.js"; "boot.js";
      "mermaid.wasm"; "THIRD_PARTY_NOTICES.md";
      "third_party_notices.md"; "index.html"; "a/b/c" ];
  List.iteri (fun i k ->
    pb (Printf.sprintf "web%02d" i) (S.is_web_asset k))
    [ ""; "/"; "/assets/a"; "assets/a"; "//assets/a"; "/LICENSE";
      "LICENSE"; "//LICENSE"; "/index.html"; "/favicon.ico";
      "///assets/a"; "/assets"; "/\255assets/a" ];
  (* content type *)
  List.iteri (fun i k ->
    p (Printf.sprintf "ct%02d" i) (S.asset_content_type k))
    [ ""; "x"; ".js"; "js"; "x.js"; "x.JS"; "x.mjs"; "x.css";
      "x.html"; "x.htm"; "x.json"; "x.map"; "x.webmanifest";
      "x.wasm"; "x.svg"; "x.svg.body"; "x.SVG.BODY"; "x.body";
      "x.dic"; "x.aff"; "x.png"; "x.jpg"; "x.jpeg"; "x.gif";
      "x.webp"; "x.ico"; "x.woff2"; "x.woff"; "x.ttf"; "x.md";
      "x.txt"; "x.mp3"; "x.wav"; "x.mp4"; "x.webm"; "x.opus";
      "x.ogg"; "x.flac"; "x.pdf"; "x.avif"; "x.bmp"; "x.csv";
      "x.xml"; "x.otf"; "x.eot"; "x.js "; "x.js/evil";
      "x.html.js"; "x.js.html"; "dir/x.PNG?v=1"; "\xc3\xa9.JS";
      "x.tar.gz"; ".dic"; "x.dic.txt"; "x.txt.dic" ];
  (* csp *)
  p "csp0" (S.web_csp ());
  p "csp-hash" (S.web_csp ~hash:"abc+/=" ());
  p "csp-space" (S.web_csp ~hash:" " ());
  p "csp-quote" (S.web_csp ~hash:"a'b" ());
  (* theme preload *)
  List.iteri (fun i h ->
    po (Printf.sprintf "tp%02d" i) (S.theme_preload_script h))
    [ "";
      "no needle here";
      "<script id=\"oc-theme-preload-script\">BODY</script>";
      "<script id=\"oc-theme-preload-script\" src=\"x.js\">BODY</script>";
      "<script src=\"x.js\" id=\"oc-theme-preload-script\">BODY</script>";
      "<SCRIPT ID=\"OC-THEME-PRELOAD-SCRIPT\">BoDy</SCRIPT>";
      "oc-theme-preload-script>plain</script>";
      "xx oc-theme-preload-script>plain</script>tail";
      "<div src=x> oc-theme-preload-script>b</script>";
      "<div src=x><script id=\"oc-theme-preload-script\">b</script>";
      "<script id=\"oc-theme-preload-script\"></script>";
      "<script id=\"oc-theme-preload-script\">unclosed";
      "<script id=\"oc-theme-preload-script\"";
      "<script id=\"oc-theme-preload-script\">a</scriptx>b</script>";
      "<script id=\"oc-theme-preload-script\">a</ script>b";
      "<script xsrc=\"y\" id=\"oc-theme-preload-script\">b</script>";
      "<script src =\"y\" id=\"oc-theme-preload-script\">b</script>";
      "<script SRC=\"y\" id=\"oc-theme-preload-script\">b</script>";
      "<script src=\"oc-theme-preload-script\">b</script>";
      "src=oc-theme-preload-script>b</script>";
      "<oc-theme-preload-script>b</script>";
      "oc-theme-preload-script";
      "oc-theme-preload-scrip> b </script>";
      "<script id=\"oc-theme-preload-script\">first</script>\
       <script id=\"oc-theme-preload-script\">second</script>";
      "<script src=\"x\" id=\"oc-theme-preload-script\">first</script>\
       <script id=\"oc-theme-preload-script\">second</script>";
      "<script id=\"oc-theme-preload-script\">a<script>b</script>c</script>";
      "a>b<oc-theme-preload-script data-x=\"1>2\">body</script>";
      "<script id='oc-theme-preload-script'>sq</script>";
      "\255<script id=\"oc-theme-preload-script\">\254</script>";
      "<script id=\"oc-theme-preload-script\">line1\nline2</script >";
      "text <b>bold</b> oc-theme-preload-script>after</script>";
      "<script id=\"oc-theme-preload-script\">x</ScRiPt>";
      "oc-theme-preload-script></script>";
      "< script id=\"oc-theme-preload-script\">sp</script>" ];
  (* etag *)
  let etag l digest brotli =
    match (try Ok (S.web_etag ~digest_hex:digest ~brotli)
           with Failure m -> Error m
              | Invalid_argument m -> Error ("ia:" ^ m)) with
    | Ok s -> p l s
    | Error m -> p l ("<err>" ^ m)
  in
  etag "etag-empty" "" false;
  etag "etag-empty-br" "" true;
  etag "etag-5" "abcde" false;
  etag "etag-6" "000000" false;
  etag "etag-6-ff" "ffffff" false;
  etag "etag-11" "0123456789a" false;
  etag "etag-12" "0123456789ab" false;
  etag "etag-24" "0123456789abcdef01234567" false;
  etag "etag-24-br" "0123456789abcdef01234567" true;
  etag "etag-64"
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    false;
  etag "etag-64-br"
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    true;
  etag "etag-upper" "ABCDEF012345" false;
  etag "etag-bad-first" "zz0000" false;
  etag "etag-bad-mid" "0000zz000000" false;
  etag "etag-bad-tail-rem" "000000z" false;
  etag "etag-bad-tail-rem5" "000000zzzzz" false;
  etag "etag-bad-in-second-group" "0000000000zz" false;
  etag "etag-underscore" "0_0000" false;
  etag "etag-underscore-lead" "_10000" false;
  etag "etag-plus" "+10000" false;
  etag "etag-space" " 10000" false;
  etag "etag-0x-pair" "0x0000" false;
  (* if-none-match *)
  List.iteri (fun i (h, e) ->
    pb (Printf.sprintf "inm%02d" i) (S.if_none_match_matches h e))
    [ (None, "\"a\"");
      (Some "*", "\"a\"");
      (Some " * ", "\"a\"");
      (Some "\t*\n", "\"a\"");
      (Some "\012*\012", "\"a\"");
      (Some "\011*\011", "\"a\"");
      (Some "\"a\"", "\"a\"");
      (Some "\"a\"", "\"b\"");
      (Some "\"a\", \"b\"", "\"b\"");
      (Some "W/\"a\"", "\"a\"");
      (Some "\"a\"", "W/\"a\"");
      (Some "W/\"a\"", "W/\"a\"");
      (Some "\"a\"", "w/\"a\"");
      (Some "a", "\"a\"");
      (Some "", "\"a\"");
      (Some "   ", "\"a\"");
      (Some "\"*\"", "\"a\"");
      (Some "\"*\"", "\"*\"");
      (Some "*, \"a\"", "\"a\"");
      (Some "*, \"b\"", "\"a\"");
      (Some "\"a", "\"a\"");
      (Some "\"a\" junk \"b\"", "\"b\"");
      (Some "\"a\\\"b\"", "\"a\\\"");
      (Some "\"\"", "\"\"");
      (Some "\"a\"", "a");
      (Some "*", "a");
      (Some "\"a\"", "W/a");
      (Some "W/ \"a\"", "\"a\"");
      (Some "\"a\",\"a\"", "\"a\"");
      (Some "\"-br\"", "\"x-br\"");
      (Some "\"x-br\"", "\"x-br\"") ];
  (* accepts brotli *)
  List.iteri (fun i h ->
    pb (Printf.sprintf "br%02d" i) (S.accepts_brotli h))
    [ None; Some ""; Some "br"; Some "BR"; Some " br ";
      Some "gzip"; Some "gzip, br"; Some "br;q=0"; Some "br;q=0.";
      Some "br;q=0.0"; Some "br;q=0.00"; Some "br;q=0.01";
      Some "br;q=00"; Some "br;q=1"; Some "br;q="; Some "br;q=.";
      Some "br;q=0x"; Some "br; q =0"; Some "br;q=0 ";
      Some "br;Q=0"; Some "br;q=0;q=1"; Some "br;q=1;q=0";
      Some "gzip, br;q=0, br"; Some "brx"; Some "xbr";
      Some ";br"; Some "br;"; Some "br;q=0.0001";
      Some "br;q=0.0000"; Some "\tbr\t;\tq=0\t";
      Some "deflate, gzip;q=1.0, *;q=0.5";
      Some "br;q=0,br;q=0"; Some "br ;q=0"; Some "br;foo=bar";
      Some "br;foo=q=0"; Some ",br"; Some "br,"; Some "b r" ]
