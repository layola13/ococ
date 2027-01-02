let p fmt = Printf.printf (fmt ^^ "\n%!")
module D = Drive_manifest
module W = Websocket

let show_resolve label env =
  let getenv k = List.assoc_opt k env in
  match D.resolve ~getenv () with
  | Ok m -> p "dm resolve %s Ok %s %s" label m.D.ui m.D.backend
  | Error e ->
      p "dm resolve %s Error reason=%s path=%s msg=%s" label e.D.reason
        (match e.D.path with None -> "None" | Some x -> x) e.D.message

let () =
  List.iter (fun v -> p "dm ep %S %b" v (D.valid_endpoint v))
    ["ws://127.0.0.1:4611686018427387903";
     "ws://127.0.0.1:4611686018427387904";
     "ws://127.0.0.1:000"; "ws://127.0.0.1:00/path"];
  let dir = "/tmp/xhj_rattle14_fix" in
  (try Unix.mkdir dir 0o755 with _ -> ());
  let write name contents =
    let oc = open_out_bin (dir ^ "/" ^ name) in
    output_string oc contents; close_out oc in
  write "good.json"
    {|{"endpoints":{"ui":"ws://127.0.0.1:1","backend":"ws://127.0.0.1:2"}}|};
  write "bad.json" {|{"endpoints":{}}|};
  (try Unix.mkdir (dir ^ "/dir.json") 0o755 with _ -> ());
  show_resolve "unset" [];
  show_resolve "empty" [("OPENCODE_DRIVE","")];
  show_resolve "badname" [("OPENCODE_DRIVE","-x")];
  show_resolve "one" [("OPENCODE_DRIVE","1")];
  show_resolve "good-reg" [("OPENCODE_DRIVE","good");
                            ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "bad-reg" [("OPENCODE_DRIVE","bad");
                           ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "missing-reg" [("OPENCODE_DRIVE","nope");
                               ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "dir-reg" [("OPENCODE_DRIVE","dir");
                           ("DRIVE_REGISTRY_DIR",dir)];
  show_resolve "xdg" [("OPENCODE_DRIVE","good");
                       ("XDG_STATE_HOME","/state")];
  show_resolve "home" [("OPENCODE_DRIVE","good"); ("HOME","/home/u")];
  show_resolve "nohome" [("OPENCODE_DRIVE","good")];
  show_resolve "reg-empty" [("OPENCODE_DRIVE","good");
                             ("DRIVE_REGISTRY_DIR","")];
  show_resolve "xdg-empty" [("OPENCODE_DRIVE","good");
                             ("XDG_STATE_HOME",""); ("HOME","/h")];
  show_resolve "reg-slash" [("OPENCODE_DRIVE","good");
                             ("DRIVE_REGISTRY_DIR",dir ^ "/")];
  (* websocket boundaries *)
  let feed1 label chunk =
    let parser = W.make_parser () in
    match W.feed parser chunk with
    | W.Frames fs -> p "ws %s Frames %d pending=%d" label
        (List.length fs) (String.length parser.W.pending)
    | W.Protocol_error e -> p "ws %s Error(%s) pending=%d" label e
        (String.length parser.W.pending) in
  (* 64MiB exactly: 00 00 00 00 04 00 00 00 *)
  feed1 "exact64m" "\x81\xff\x00\x00\x00\x00\x04\x00\x00\x00";
  feed1 "64m+1" "\x81\xff\x00\x00\x00\x00\x04\x00\x00\x01";
  feed1 "64m-1" "\x81\xff\x00\x00\x00\x00\x03\xff\xff\xff";
  (* unmasked check precedes length check? *)
  feed1 "unmasked-huge" "\x81\x7f\x00\x00\x00\x00\x04\x00\x00\x01";
  (* partial pending retained across protocol error *)
  let parser = W.make_parser () in
  ignore (W.feed parser "\x81");
  (match W.feed parser "\x02hi" with
   | W.Frames _ -> p "ws pending-err Frames pending=%S" parser.W.pending
   | W.Protocol_error e ->
       p "ws pending-err Error(%s) pending=%S" e parser.W.pending);
  (* complete frame then error in same chunk: frames lost? *)
  let masked1 =
    "\x81\x81\x01\x02\x03\x04" ^ String.make 1 (Char.chr (Char.code 'a' lxor 1)) in
  feed1 "frame+unmasked" (masked1 ^ "\x81\x02hi");
  feed1 "frame+partial" (masked1 ^ "\x81");
  (* opcode other / close / ping payload passthrough, fin false *)
  feed1 "other3" "\x83\x80\x01\x02\x03\x04";
  feed1 "nofin" "\x01\x81\x01\x02\x03\x04\x60";
  List.iter (fun n ->
    try p "ws enc other%d %d" n
          (Char.code (W.encode_frame (W.Other n) "").[0])
    with e -> p "ws enc other%d exn %s" n (Printexc.to_string e))
    [15; 16; 127; 128; 255; 256];
  (* ai_job direct dup fields *)
  let body = Json.Object [("status", Json.String "done");
                          ("status", Json.String "failed")] in
  p "aj dup-direct %s"
    (match Ai_job_outcomes.xai_video_status body with
     | Ai_job_outcomes.Completed -> "Completed" | _ -> "other")
