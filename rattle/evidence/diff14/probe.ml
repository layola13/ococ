let p fmt = Printf.printf (fmt ^^ "\n%!")
module A = Ai_job_outcomes
module D = Drive_manifest
module O = Oauth_page
module W = Websocket

let show_outcome = function
  | A.Running -> "Running" | A.Completed -> "Completed"
  | A.Cancelled -> "Cancelled" | A.Expired -> "Expired"
  | A.Failed t -> "Failed(" ^ t ^ ")"
  | A.Invalid_output m -> "Invalid(" ^ m ^ ")"

let j s = match Json.parse s with Ok v -> v | Error e -> failwith e.Json.message

let () =
  (* ai_job *)
  p "aj state dup %s" (A.state_of [("a","x");("a","y")] "a");
  p "aj state miss %s" (A.state_of [] "a");
  p "aj fail none %s some-miss %s" (A.failure_of [] None)
    (A.failure_of [("c","T")] (Some "z"));
  List.iter (fun (raw, mapped) ->
    p "aj status %s->%s %s" raw mapped
      (show_outcome (A.status ~name:"N" ~table:[(raw,mapped)] ~raw
                       ~failed_tag:"FT")))
    [("r","running");("c","completed");("x","cancelled");("e","expired");
     ("f","failed");("w","weird");("u","unknown")];
  p "aj status unknown %s"
    (show_outcome (A.status ~name:"N\"\\\n\x01\x7f\x80" ~table:[]
                     ~raw:"a\"b\\c\nd\x01\x7f\x80" ~failed_tag:"FT"));
  List.iter (fun o ->
    p "aj result %s msg=[%s]" (A.result_failure o)
      (A.unfinished_message ~name:"Gen" ~id:"id1" o))
    [A.Running; A.Completed; A.Cancelled; A.Expired; A.Failed "T";
     A.Invalid_output "m"];
  List.iter (fun s ->
    p "aj xai %s => %s" s (show_outcome (A.xai_video_status (j s))))
    [ {|{"status":"done"}|}; {|{"status":"failed","error":{"code":"permission_denied"}}|};
      {|{"status":"failed","error":{"code":"nope"}}|};
      {|{"status":"failed"}|}; {|{"status":"failed","error":"x"}|};
      {|{"status":"failed","error":{"code":123}}|};
      {|{"status":1}|}; {|{}|}; {|[]|}; {|"done"|};
      {|{"status":"done","status":"failed"}|};
      {|{"status":"bogus"}|} ];
  List.iter (fun s ->
    p "aj mm %s => %s" s (show_outcome (A.minimax_video_status (j s))))
    [ {|{"task":{"status":"succeeded"}}|};
      {|{"status":"succeeded"}|};
      {|{"task":{"status":"failed","error":{"code":1002}}}|};
      {|{"task":{"status":"failed","error":{"code":1002.0}}}|};
      {|{"task":{"status":"failed","error":{"code":"1002"}}}|};
      {|{"task":{"status":"failed","error":{"code":true}}}|};
      {|{"task":"x","status":"succeeded"}|};
      {|{"task":{},"status":"succeeded"}|};
      {|{"task":null,"status":"succeeded"}|} ];
  List.iter (fun s ->
    p "aj qi %s => %s" s (show_outcome (A.queued_image_status (j s)));
    p "aj aai %s => %s" s (show_outcome (A.assemblyai_status (j s))))
    [ {|{"status":"pending"}|}; {|{"status":"done"}|};
      {|{"status":"error"}|}; {|{"status":"queued"}|};
      {|{"status":"failed"}|}; {|{}|} ];
  (* drive *)
  List.iter (fun n -> p "dm name %S %b" n (D.valid_name n))
    [""; "a"; "1"; "-a"; ".a"; "_a"; "a.b_c-d9"; "a/b"; "a b";
     String.make 64 'a'; String.make 65 'a'; "a\x80"; "\xc3\xa9"];
  List.iter (fun v -> p "dm ep %S %b" v (D.valid_endpoint v))
    ["ws://127.0.0.1:0"; "ws://127.0.0.1:40900"; "ws://127.0.0.1:65536";
     "ws://127.0.0.1:999999999999999999999"; "ws://127.0.0.1:040900";
     "ws://127.0.0.1:+40900"; "ws://127.0.0.1:0x10";
     "ws://127.0.0.1:4_0900"; "ws://127.0.0.1:-1";
     "ws://127.0.0.1:40900/path"; "ws://127.0.0.1:/path";
     "ws://127.0.0.1:40900?x"; "ws://127.0.0.1:40900#x";
     "ws://127.0.0.1:"; "ws://127.0.0.1"; "wss://127.0.0.1:40900";
     "ws://localhost:40900"; "ws://127.0.0.1:40900/";
     "ws://127.0.0.1: 40900"; "ws://127.0.0.1:40900 "];
  let show_decode s =
    match D.decode s with
    | Ok m ->
        Printf.sprintf "Ok ui=%s be=%s vp=%s tl=%s" m.D.ui m.D.backend
          (match m.D.viewport with None -> "None"
           | Some (c,r) -> Printf.sprintf "%dx%d" c r)
          (match m.D.timeline with None -> "None" | Some t -> t)
    | Error e -> "Error(" ^ e ^ ")"
  in
  List.iter (fun s -> p "dm decode %s => %s" s (show_decode s))
    [ {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":80,"rows":24},"recording":{"timeline":"/tmp/t"}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":0,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":80.0,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":8e1,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":null}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":null}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":{"timeline":"rel"}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":{"timeline":""}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1"}}|};
      {|{"endpoints":null}|}; {|{}|}; {|[]|}; {|{bad|}; {||};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","ui":"bad","backend":"ws://127.0.0.1:2"}}|} ];
  (* oauth *)
  p "oa escape [%s]" (O.escape_html "<a href=\"x\">&'</a>\x00\xff");
  p "oa script_string [%s]" (O.script_string "</script><b>\"\\\n\x01\xc3\xa9");
  let card = O.render_card ~status:"st<\">" ~headline:"H<&"
      ~message:"M<raw>&" ~detail:" \t\n\r D<& \x0b " ~footnote:"F<&" () in
  p "oa card len=%d" (String.length card);
  p "oa card head [%s]" (String.sub card 0 90);
  let card2 = O.render_card ~status:"success" ~headline:"H"
      ~message:"M" ~detail:"  \t\n " ~footnote:"F" () in
  p "oa card2 hidden=%b" (try ignore (Str.search_forward (Str.regexp_string "hidden>") card2 0); true with Not_found -> false);
  List.iter (fun (label, s) -> p "oa %s len=%d md5=%s" label
      (String.length s) (Digest.to_hex (Digest.string s)))
    [("success-none", O.success ());
     ("success-prov", O.success ~provider:"P<&" ());
     ("success-noclose", O.success ~auto_close:false ());
     ("error", O.error "detail<&");
     ("error-prov", O.error ~provider:"P" "d");
     ("cancelled", O.cancelled ());
     ("bootstrap", O.bootstrap ~token_path:"/tok</script>" ());
     ("bootstrap-prov", O.bootstrap ~token_path:"/t" ~provider:"P<&" ());
     ("doc", O.render_document ~title:"T<&" ~body:"B<raw>" ());
     ("doc-script", O.render_document ~title:"T" ~body:"B" ~script:"S<raw>" ())];
  (* websocket *)
  p "ws accept %s" (W.accept_key "dGhlIHNhbXBsZSBub25jZQ==");
  p "ws handshake [%s]" (W.handshake_response "dGhlIHNhbXBsZSBub25jZQ==");
  p "ws b64 %s %s %s %s" (W.base64_encode "") (W.base64_encode "f")
    (W.base64_encode "fo") (W.base64_encode "foo\x00\xff");
  p "ws hex %S %S" (W.hex_to_bytes "00ffzz") (W.hex_to_bytes "abc");
  List.iter (fun n ->
    let f = W.encode_frame W.Binary (String.make n 'x') in
    p "ws enc len=%d framelen=%d hdr=%s" n (String.length f)
      (String.concat "," (List.init (min 10 (String.length f))
        (fun i -> string_of_int (Char.code f.[i])))))
    [0; 1; 125; 126; 65535; 65536];
  p "ws enc finfalse %d %d"
    (Char.code (W.encode_frame ~fin:false W.Text "hi").[0])
    (Char.code (W.encode_frame (W.Other 3) "").[0]);
  (try p "ws enc other200 %d" (Char.code (W.encode_frame (W.Other 200) "").[0])
   with e -> p "ws enc other200 exn %s" (Printexc.to_string e));
  (try p "ws enc otherneg %d" (Char.code (W.encode_frame (W.Other (-1)) "").[0])
   with e -> p "ws enc otherneg exn %s" (Printexc.to_string e));
  List.iter (fun code ->
    try
      let f = W.close_frame ~reason:"bye" code in
      p "ws close %d payload-code=%s len=%d" code
        (match W.close_code (String.sub f 2 (String.length f - 2)) with
         | Some c -> string_of_int c | None -> "None")
        (String.length f)
    with e -> p "ws close %d exn %s" code (Printexc.to_string e))
    [1000; 0; 65535; 65536; -1; 100000];
  p "ws closecode %s %s"
    (match W.close_code "\x03" with Some c -> string_of_int c | None -> "None")
    (match W.close_code "" with Some c -> string_of_int c | None -> "None");
  let masked opcode payload =
    let mask = "\x01\x02\x03\x04" in
    let len = String.length payload in
    let hdr =
      if len < 126 then String.make 2 '\x00'
      else if len <= 0xffff then String.make 4 '\x00'
      else String.make 10 '\x00' in
    let hdr = Bytes.of_string hdr in
    Bytes.set hdr 0 (Char.chr (0x80 lor opcode));
    if len < 126 then Bytes.set hdr 1 (Char.chr (0x80 lor len))
    else if len <= 0xffff then begin
      Bytes.set hdr 1 (Char.chr (0x80 lor 126));
      Bytes.set hdr 2 (Char.chr (len lsr 8));
      Bytes.set hdr 3 (Char.chr (len land 0xff))
    end else begin
      Bytes.set hdr 1 (Char.chr (0x80 lor 127));
      for i = 0 to 7 do
        Bytes.set hdr (2+i) (Char.chr ((len lsr (8*(7-i))) land 0xff))
      done
    end;
    Bytes.to_string hdr ^ mask ^
    String.init len (fun i ->
      Char.chr (Char.code payload.[i] lxor Char.code mask.[i mod 4]))
  in
  let show_feed label parser chunk =
    match W.feed parser chunk with
    | W.Frames fs ->
        p "ws feed %s Frames[%s] pending=%d" label
          (String.concat ";" (List.map (fun (f : W.frame) ->
             Printf.sprintf "%b/%d/%S" f.W.fin
               (W.int_of_opcode f.W.opcode) f.W.payload) fs))
          (String.length parser.W.pending)
    | W.Protocol_error e ->
        p "ws feed %s Error(%s) pending=%d" label e
          (String.length parser.W.pending)
  in
  let parser = W.make_parser () in
  show_feed "empty" parser "";
  show_feed "one-byte" parser "\x81";
  show_feed "rest" parser (String.sub (masked 1 "hello") 1 10);
  show_feed "two" parser (masked 1 "a" ^ masked 2 "bc");
  show_feed "unmasked" parser "\x81\x02hi";
  show_feed "after-error" parser (masked 1 "ok");
  let p2 = W.make_parser () in
  show_feed "rsv" p2 (let s = Bytes.of_string (masked 1 "x") in
                      Bytes.set s 0 '\xf1'; Bytes.to_string s);
  show_feed "len126-partial-hdr" p2 "\x81\xfe\x00";
  show_feed "len126-rest" p2 (String.sub (masked 1 (String.make 200 'y')) 3 205);
  let p3 = W.make_parser () in
  show_feed "huge64" p3 "\x81\xff\x00\x00\x00\x04\x00\x00\x00\x01";
  let p4 = W.make_parser () in
  show_feed "neg64" p4 "\x81\xff\xff\xff\xff\xff\xff\xff\xff\xff";
  let p5 = W.make_parser () in
  show_feed "exact64m-hdr" p5 "\x81\xff\x00\x00\x00\x04\x00\x00\x00\x00";
  p "ws sha1 empty %s abc %s long %s" (Project_id.sha1_hex "")
    (Project_id.sha1_hex "abc")
    (Project_id.sha1_hex (String.make 1000000 'a'))
