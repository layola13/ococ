(* Differential driver, slice 14: ai_job_outcomes /
   drive_manifest / oauth_page / websocket (+ sha1 subset).
   Mirrors src/main14.rt scenario for scenario; drive
   resolve runs on a real FS fixture, Rattle on a fake FS
   mirror. *)
let p fmt = Printf.printf (fmt ^^ "\n%!")
module A = Ai_job_outcomes
module D = Drive_manifest
module O = Oauth_page
module W = Websocket

let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf

let show_hex label s =
  let h = hex s in
  p "%s len=%d" label (String.length s);
  let rec go i =
    if i < String.length h then begin
      let n = min 100 (String.length h - i) in
      p "%s" (String.sub h i n);
      go (i + n)
    end
  in
  go 0

let show_outcome = function
  | A.Running -> "Running" | A.Completed -> "Completed"
  | A.Cancelled -> "Cancelled" | A.Expired -> "Expired"
  | A.Failed t -> "Failed(" ^ t ^ ")"
  | A.Invalid_output m -> "Invalid(" ^ hex m ^ ")"

let j s = match Json.parse s with Ok v -> v | Error e -> failwith e.Json.message

let () =
  (* ai_job_outcomes *)
  List.iter (fun (label, table) ->
    List.iter (fun (k, v) -> p "aj table %s %s=%s state=%s" label k v
                 (A.state_of table k)) table;
    p "aj table %s miss=%s" label (A.state_of table "nope"))
    [("xai-status", A.xai_video_status_table);
     ("xai-failure", A.xai_video_failure_table);
     ("mm-status", A.minimax_video_status_table);
     ("mm-failure", A.minimax_video_failure_table)];
  p "aj fail none=%s miss=%s hit=%s" (A.failure_of [] None)
    (A.failure_of [("c","T")] (Some "z"))
    (A.failure_of [("c","T");("c","U")] (Some "c"));
  List.iter (fun (raw, mapped) ->
    p "aj status %s->%s %s" raw mapped
      (show_outcome (A.status ~name:"N" ~table:[(raw,mapped)] ~raw
                       ~failed_tag:"FT")))
    [("r","running");("c","completed");("x","cancelled");("e","expired");
     ("f","failed");("w","weird");("u","unknown");("","running")];
  p "aj status unknown %s"
    (show_outcome (A.status ~name:"N\"\\\n\x01\x7f\x80" ~table:[]
                     ~raw:"a\"b\\c\nd\x01\x7f\x80" ~failed_tag:"FT"));
  List.iter (fun o ->
    p "aj result %s msg=%s" (A.result_failure o)
      (hex (A.unfinished_message ~name:"Gen" ~id:"id1" o)))
    [A.Running; A.Completed; A.Cancelled; A.Expired; A.Failed "T";
     A.Invalid_output "m"];
  List.iter (fun s ->
    p "aj xai %s => %s" (hex s) (show_outcome (A.xai_video_status (j s))))
    [ {|{"status":"pending"}|}; {|{"status":"queued"}|};
      {|{"status":"running"}|}; {|{"status":"processing"}|};
      {|{"status":"in_progress"}|}; {|{"status":"done"}|};
      {|{"status":"completed"}|}; {|{"status":"cancelled"}|};
      {|{"status":"canceled"}|}; {|{"status":"expired"}|};
      {|{"status":"failed","error":{"code":"invalid_argument"}}|};
      {|{"status":"failed","error":{"code":"failed_precondition"}}|};
      {|{"status":"failed","error":{"code":"permission_denied"}}|};
      {|{"status":"failed","error":{"code":"imagine:content-moderated"}}|};
      {|{"status":"failed","error":{"code":"nope"}}|};
      {|{"status":"failed"}|}; {|{"status":"failed","error":"x"}|};
      {|{"status":"failed","error":{"code":123}}|};
      {|{"status":"failed","error":null}|};
      {|{"status":1}|}; {|{"status":null}|}; {|{}|}; {|[]|};
      {|"done"|}; {|null|};
      {|{"status":"done","status":"failed"}|};
      {|{"status":"bogus"}|} ];
  List.iter (fun s ->
    p "aj mm %s => %s" (hex s) (show_outcome (A.minimax_video_status (j s))))
    [ {|{"task":{"status":"queued"}}|}; {|{"task":{"status":"running"}}|};
      {|{"task":{"status":"succeeded"}}|};
      {|{"task":{"status":"cancelled"}}|};
      {|{"task":{"status":"expired"}}|};
      {|{"status":"succeeded"}|};
      {|{"task":{"status":"failed","error":{"code":1002}}}|};
      {|{"task":{"status":"failed","error":{"code":1004}}}|};
      {|{"task":{"status":"failed","error":{"code":1026}}}|};
      {|{"task":{"status":"failed","error":{"code":1027}}}|};
      {|{"task":{"status":"failed","error":{"code":1039}}}|};
      {|{"task":{"status":"failed","error":{"code":2013}}}|};
      {|{"task":{"status":"failed","error":{"code":2049}}}|};
      {|{"task":{"status":"failed","error":{"code":1002.0}}}|};
      {|{"task":{"status":"failed","error":{"code":"1002"}}}|};
      {|{"task":{"status":"failed","error":{"code":true}}}|};
      {|{"task":{"status":"failed"}}|};
      {|{"task":"x","status":"succeeded"}|};
      {|{"task":{},"status":"succeeded"}|};
      {|{"task":null,"status":"succeeded"}|};
      {|{}|}; {|[]|} ];
  List.iter (fun s ->
    p "aj qi %s => %s" (hex s) (show_outcome (A.queued_image_status (j s)));
    p "aj aai %s => %s" (hex s) (show_outcome (A.assemblyai_status (j s))))
    [ {|{"status":"pending"}|}; {|{"status":"done"}|};
      {|{"status":"error"}|}; {|{"status":"queued"}|};
      {|{"status":"processing"}|}; {|{"status":"completed"}|};
      {|{"status":"failed"}|}; {|{}|}; {|{"status":"bogus"}|} ];
  let dup = Json.Object [("status", Json.String "done");
                         ("status", Json.String "failed")] in
  p "aj dup-direct %s field=%s" (show_outcome (A.xai_video_status dup))
    (match A.field_string dup "status" with Some s -> s | None -> "None");
  p "aj field nonobj %b %b"
    (A.field (Json.Array []) "x" = None)
    (A.field_string (Json.String "x") "x" = None);
  (* drive_manifest *)
  List.iter (fun n -> p "dm name %s %b" (hex n) (D.valid_name n))
    [""; "a"; "1"; "Z"; "-a"; ".a"; "_a"; "a.b_c-d9"; "a/b"; "a b";
     "a..b"; String.make 64 'a'; String.make 65 'a'; "a\x80";
     "\xc3\xa9"; "a\nb"];
  List.iter (fun v -> p "dm ep %s %b" (hex v) (D.valid_endpoint v))
    ["ws://127.0.0.1:0"; "ws://127.0.0.1:40900"; "ws://127.0.0.1:65536";
     "ws://127.0.0.1:4611686018427387903";
     "ws://127.0.0.1:4611686018427387904";
     "ws://127.0.0.1:999999999999999999999"; "ws://127.0.0.1:040900";
     "ws://127.0.0.1:000"; "ws://127.0.0.1:+40900";
     "ws://127.0.0.1:0x10"; "ws://127.0.0.1:4_0900";
     "ws://127.0.0.1:-1"; "ws://127.0.0.1:40900/path";
     "ws://127.0.0.1:40900/a/b?c#d"; "ws://127.0.0.1:/path";
     "ws://127.0.0.1:40900?x"; "ws://127.0.0.1:40900#x";
     "ws://127.0.0.1:"; "ws://127.0.0.1"; "wss://127.0.0.1:40900";
     "ws://localhost:40900"; "ws://127.0.0.1:40900/";
     "ws://127.0.0.1: 40900"; "ws://127.0.0.1:40900 ";
     "ws://127.0.0.1:40900//"; ""];
  let show_manifest (m : D.t) =
    Printf.sprintf "ui=%s be=%s vp=%s tl=%s" m.D.ui m.D.backend
      (match m.D.viewport with None -> "None"
       | Some (c,r) -> Printf.sprintf "%dx%d" c r)
      (match m.D.timeline with None -> "None" | Some t -> t)
  in
  p "dm defaults %s" (show_manifest D.defaults);
  let show_decode s =
    match D.decode s with
    | Ok m -> "Ok " ^ show_manifest m
    | Error e -> "Error(" ^ e ^ ")"
  in
  List.iter (fun s -> p "dm decode %s => %s" (hex s) (show_decode s))
    [ {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1/path","backend":"ws://127.0.0.1:2"},"viewport":{"cols":80,"rows":24},"recording":{"timeline":"/tmp/t"},"extra":1}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":1,"rows":4611686018427387903}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":0,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":-5,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":80.0,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":8e1,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":"80","rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":4611686018427387904,"rows":24}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":null}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":null}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":{}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":{"timeline":"rel"}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":{"timeline":""}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"recording":{"timeline":"/"}}|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1"}}|};
      {|{"endpoints":{"ui":"bad","backend":"ws://127.0.0.1:2"}}|};
      {|{"endpoints":null}|}; {|{"endpoints":[]}|}; {|{}|}; {|[]|};
      {|{bad|}; {||}; {|null|};
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","ui":"bad","backend":"ws://127.0.0.1:2"}}|};
      (* viewport error wins over timeline error *)
      {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{},"recording":{}}|} ];
  let dir = "/tmp/xhj_rattle14_fix" in
  (try Unix.mkdir dir 0o755 with _ -> ());
  let write name contents =
    let oc = open_out_bin (dir ^ "/" ^ name) in
    output_string oc contents; close_out oc in
  write "good.json"
    {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"},"viewport":{"cols":80,"rows":24}}|};
  write "bad.json" {|{"endpoints":{}}|};
  write "broken.json" "{oops";
  (try Unix.mkdir (dir ^ "/dir.json") 0o755 with _ -> ());
  let show_resolve label env =
    let calls = ref [] in
    let getenv k =
      calls := k :: !calls;
      List.assoc_opt k env in
    let result =
      match D.resolve ~getenv () with
      | Ok m -> "Ok " ^ show_manifest m
      | Error e ->
          Printf.sprintf "Error reason=%s path=%s msg=%s" e.D.reason
            (match e.D.path with None -> "None" | Some x -> x) e.D.message
    in
    p "dm resolve %s %s calls=%s" label result
      (String.concat "," (List.rev !calls))
  in
  show_resolve "unset" [];
  show_resolve "empty" [("OPENCODE_DRIVE","")];
  show_resolve "badname" [("OPENCODE_DRIVE","-x")];
  show_resolve "one" [("OPENCODE_DRIVE","1")];
  show_resolve "good-reg" [("OPENCODE_DRIVE","good");
                            ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "bad-reg" [("OPENCODE_DRIVE","bad");
                           ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "broken-reg" [("OPENCODE_DRIVE","broken");
                              ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "missing-reg" [("OPENCODE_DRIVE","nope");
                               ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "dir-reg" [("OPENCODE_DRIVE","dir");
                           ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "xdg" [("OPENCODE_DRIVE","good");
                       ("XDG_STATE_HOME","/state"); ("HOME","/h")];
  show_resolve "home" [("OPENCODE_DRIVE","good"); ("HOME","/home/u")];
  show_resolve "nohome" [("OPENCODE_DRIVE","good")];
  show_resolve "reg-empty" [("OPENCODE_DRIVE","good");
                             ("DRIVE_REGISTRY_DIR","")];
  show_resolve "xdg-empty" [("OPENCODE_DRIVE","good");
                             ("XDG_STATE_HOME",""); ("HOME","/h")];
  show_resolve "reg-slash" [("OPENCODE_DRIVE","good");
                             ("DRIVE_REGISTRY_DIR",dir ^ "/")];
  show_resolve "home-slash" [("OPENCODE_DRIVE","good");
                              ("HOME","/home/u/")];
  (* oauth_page *)
  show_hex "oa escape" (O.escape_html "<a href=\"x\">&'</a>\x00\xff\x80");
  show_hex "oa escape-empty" (O.escape_html "");
  show_hex "oa script_string"
    (O.script_string "</script><b>\"\\\n\x01\xc3\xa9<");
  show_hex "oa light" O.light_vars;
  show_hex "oa dark" O.dark_vars;
  show_hex "oa styles" O.styles;
  show_hex "oa wordmark" O.wordmark;
  show_hex "oa card" (O.render_card ~status:"st<\">" ~headline:"H<&"
      ~message:"M<raw>&" ~detail:" \t\n\r D<& \x0b " ~footnote:"F<&" ());
  show_hex "oa card-nodetail" (O.render_card ~status:"success"
      ~headline:"H" ~message:"M" ~footnote:"F" ());
  show_hex "oa card-blankdetail" (O.render_card ~status:"success"
      ~headline:"H" ~message:"M" ~detail:"  \t\n\r " ~footnote:"F" ());
  show_hex "oa card-vtab" (O.render_card ~status:"success"
      ~headline:"H" ~message:"M" ~detail:"\x0bD\x0c" ~footnote:"F" ());
  show_hex "oa doc" (O.render_document ~title:"T<&" ~body:"B<raw>" ());
  show_hex "oa doc-script" (O.render_document ~title:"T" ~body:"B"
      ~script:"S<raw>" ());
  show_hex "oa success-none" (O.success ());
  show_hex "oa success-prov" (O.success ~provider:"P<&" ());
  show_hex "oa success-noclose" (O.success ~auto_close:false ());
  show_hex "oa success-prov-noclose"
    (O.success ~provider:"P" ~auto_close:false ());
  show_hex "oa error" (O.error "detail<&");
  show_hex "oa error-prov" (O.error ~provider:"P<&" "  d  ");
  show_hex "oa error-blank" (O.error "   ");
  show_hex "oa cancelled" (O.cancelled ());
  show_hex "oa cancelled-prov" (O.cancelled ~provider:"P<&" ());
  show_hex "oa bootstrap-script"
    (O.bootstrap_script ~token_path:"/tok</script>" ~provider:None);
  show_hex "oa bootstrap" (O.bootstrap ~token_path:"/tok</script>" ());
  show_hex "oa bootstrap-prov"
    (O.bootstrap ~token_path:"/t" ~provider:"P<&" ());
  (* websocket *)
  p "ws sha1 empty=%s abc=%s a56=%s a64=%s long=%s"
    (Project_id.sha1_hex "") (Project_id.sha1_hex "abc")
    (Project_id.sha1_hex (String.make 56 'a'))
    (Project_id.sha1_hex (String.make 64 'a'))
    (Project_id.sha1_hex (String.make 1000000 'a'));
  p "ws accept %s" (W.accept_key "dGhlIHNhbXBsZSBub25jZQ==");
  p "ws accept-empty %s" (W.accept_key "");
  show_hex "ws handshake" (W.handshake_response "dGhlIHNhbXBsZSBub25jZQ==");
  List.iter (fun s -> p "ws b64 %s=%s" (hex s) (W.base64_encode s))
    [""; "f"; "fo"; "foo"; "foob"; "fooba"; "foobar"; "\x00\xff\xfe"];
  List.iter (fun s -> p "ws hexbytes %s=%s" (hex s) (hex (W.hex_to_bytes s)))
    [""; "00ff"; "00FF"; "zz"; "abc"; "0g1h"; "deadbeef"];
  List.iter (fun n -> p "ws opcode %d=%d" n
                 (W.int_of_opcode (W.opcode_of_int n)))
    [0;1;2;3;7;8;9;10;11;15;-1;100];
  let show_frame label f =
    p "ws %s len=%d hdr=%s tail=%s" label (String.length f)
      (hex (String.sub f 0 (min 10 (String.length f))))
      (hex (String.sub f (max 0 (String.length f - 4))
              (min 4 (String.length f)))) in
  List.iter (fun n ->
    show_frame (Printf.sprintf "enc-%d" n)
      (W.encode_frame W.Binary (String.make n 'x')))
    [0; 1; 125; 126; 127; 65535; 65536; 70000];
  show_frame "enc-text" (W.text_frame "hello");
  show_frame "enc-pong" (W.pong_frame "hi");
  show_frame "enc-nofin" (W.encode_frame ~fin:false W.Text "hi");
  List.iter (fun n ->
    try show_frame (Printf.sprintf "enc-other%d" n)
          (W.encode_frame (W.Other n) "x")
    with e -> p "ws enc-other%d exn %s" n (Printexc.to_string e))
    [3; 15; 16; 127; 128; 200; 255; 256; -1];
  List.iter (fun (code, reason) ->
    try show_frame (Printf.sprintf "close-%d" code)
          (W.close_frame ~reason code)
    with e -> p "ws close-%d exn %s" code (Printexc.to_string e))
    [(1000,"bye"); (0,""); (65535,""); (1001,"going away");
     (65536,""); (-1,""); (100000,"")];
  List.iter (fun s -> p "ws closecode %s=%s" (hex s)
                 (match W.close_code s with
                  | Some c -> string_of_int c | None -> "None"))
    [""; "\x03"; "\x03\xe8"; "\xff\xff"; "\x03\xe8bye"];
  let masked ?(fin = true) opcode payload =
    let mask = "\x01\x02\x03\x04" in
    let len = String.length payload in
    let hdr_len = if len < 126 then 2 else if len <= 0xffff then 4 else 10 in
    let hdr = Bytes.make hdr_len '\x00' in
    Bytes.set hdr 0 (Char.chr ((if fin then 0x80 else 0) lor opcode));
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
        p "ws feed %s Frames[%s] pending=%s" label
          (String.concat ";" (List.map (fun (f : W.frame) ->
             Printf.sprintf "%b/%d/%s" f.W.fin
               (W.int_of_opcode f.W.opcode) (hex f.W.payload)) fs))
          (hex parser.W.pending)
    | W.Protocol_error e ->
        p "ws feed %s Error(%s) pending=%s" label e (hex parser.W.pending)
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
  show_feed "len126-rest" p2
    (String.sub (masked 1 (String.make 200 'y')) 3 205);
  show_feed "len64" p2 (masked 2 (String.make 66000 'z'));
  show_feed "nofin" p2 (masked ~fin:false 1 "part");
  show_feed "other3" p2 (masked 3 "");
  show_feed "ping" p2 (masked 9 "hb");
  show_feed "close" p2 (masked 8 "\x03\xe8bye");
  let p3 = W.make_parser () in
  show_feed "exact64m" p3 "\x81\xff\x00\x00\x00\x00\x04\x00\x00\x00";
  let p4 = W.make_parser () in
  show_feed "64m+1" p4 "\x81\xff\x00\x00\x00\x00\x04\x00\x00\x01";
  let p5 = W.make_parser () in
  show_feed "neg64" p5 "\x81\xff\xff\xff\xff\xff\xff\xff\xff\xff";
  let p6 = W.make_parser () in
  show_feed "unmasked-huge" p6 "\x81\x7f\x00\x00\x00\x00\x04\x00\x00\x01";
  let p7 = W.make_parser () in
  show_feed "partial1" p7 "\x81";
  show_feed "partial-err" p7 "\x02hi";
  show_feed "partial-then-ok" p7
    (String.sub (masked 1 "ok") 1 (String.length (masked 1 "ok") - 1));
  let p8 = W.make_parser () in
  show_feed "frame+unmasked" p8 (masked 1 "a" ^ "\x81\x02hi");
  let p9 = W.make_parser () in
  show_feed "frame+partial" p9 (masked 1 "a" ^ "\x81");
  show_feed "frame+partial-rest" p9
    (String.sub (masked 1 "b") 1 (String.length (masked 1 "b") - 1));
  let p10 = W.make_parser () in
  show_feed "masked-no-payload-yet" p10 "\x81\x85\x01\x02";
  show_feed "masked-payload-rest" p10 "\x03\x04\x69\x67\x6c\x68\x6e"
