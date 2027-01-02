(* Slice22 oracle probe: bus / session_blob / fs_search semantics. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b
let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let obj fields = Json.Object fields
let str s = Json.String s

let bus_probe () =
  let enc_calls = ref 0 in
  let encode j = incr enc_calls; obj [("enc", j)] in
  let d = Bus.durable ~type_:"session.created" ~version:2 ~aggregate:"sessionID" ~encode () in
  let e = Bus.ephemeral ~type_:"ping" ~encode () in
  let b = Bus.create () in
  let seen = ref [] in
  let l1 payload = seen := ("l1:" ^ payload.Bus.type_) :: !seen in
  let un1 = Bus.listen b l1 in
  let _un2 = Bus.listen b l1 in
  let _un3 = Bus.listen b (fun payload -> seen := ("l3:" ^ payload.Bus.type_) :: !seen) in
  let pay1 = Bus.publish b d (obj [("sessionID", str "s1")]) in
  pi "bus.seq1" (Option.get pay1.Bus.durable).Bus.seq;
  pi "bus.ver" (Option.get pay1.Bus.durable).Bus.version;
  p "bus.agg" (Option.get pay1.Bus.durable).Bus.aggregate_id;
  let pay2 = Bus.publish b d (obj [("sessionID", str "s1")]) in
  pi "bus.seq2" (Option.get pay2.Bus.durable).Bus.seq;
  let pay3 = Bus.publish b d (obj [("sessionID", str "s2")]) in
  pi "bus.seq-other" (Option.get pay3.Bus.durable).Bus.seq;
  let paye = Bus.publish b e (obj []) in
  pb "bus.eph-none" (paye.Bus.durable = None);
  pi "bus.enc-calls-nopersist" !enc_calls;
  pi "bus.stored-nopersist" (List.length (Bus.stored b));
  p "bus.seen" (String.concat "," (List.rev !seen));
  un1 ();
  seen := [];
  ignore (Bus.publish b e (obj []));
  p "bus.seen-after-unsub-same-closure" (String.concat "," (List.rev !seen));
  (match Bus.publish b d (obj [("other", str "x")]) with
   | _ -> p "bus.missing" "no-raise"
   | exception Failure msg -> p "bus.missing" msg);
  (match Bus.publish b d (obj [("sessionID", Json.Number "3")]) with
   | _ -> p "bus.nonstring" "no-raise"
   | exception Failure msg -> p "bus.nonstring" msg);
  (match Bus.publish b d (str "x") with
   | _ -> p "bus.nonobject" "no-raise"
   | exception Failure msg -> p "bus.nonobject" msg);
  (* failed publish: seq not consumed? *)
  let pay4 = Bus.publish b d (obj [("sessionID", str "s1")]) in
  pi "bus.seq-after-fail" (Option.get pay4.Bus.durable).Bus.seq;
  (* duplicate aggregate field: first wins *)
  let pay5 = Bus.publish b d (obj [("sessionID", str "dup"); ("sessionID", str "s1")]) in
  p "bus.dup-agg" (Option.get pay5.Bus.durable).Bus.aggregate_id;
  pi "bus.dup-seq" (Option.get pay5.Bus.durable).Bus.seq;
  let bp = Bus.create ~persist:true () in
  enc_calls := 0;
  ignore (Bus.publish bp d (obj [("sessionID", str "a")]));
  ignore (Bus.publish bp e (obj [("x", Json.Number "1")]));
  ignore (Bus.publish bp d (obj [("sessionID", str "a")]));
  pi "bus.enc-calls-persist" !enc_calls;
  List.iteri (fun i (t, j) -> p (Printf.sprintf "bus.stored%d" i) (t ^ "=" ^ Json.to_string j)) (Bus.stored bp);
  let all = Bus.publish_all bp [(e, obj []); (d, obj [("sessionID", str "a")])] in
  pi "bus.publish-all-len" (List.length all);
  pi "bus.publish-all-seq" (Option.get (List.nth all 1).Bus.durable).Bus.seq;
  (* listener raising: payload lost? later listeners? seq consumed? *)
  let br = Bus.create () in
  let after = ref 0 in
  ignore (Bus.listen br (fun _ -> failwith "boom"));
  ignore (Bus.listen br (fun _ -> incr after));
  (match Bus.publish br d (obj [("sessionID", str "r")]) with
   | _ -> p "bus.raise" "no-raise"
   | exception Failure msg -> p "bus.raise" msg);
  pi "bus.raise-after" !after;
  let br2 = Bus.create () in
  ignore (Bus.listen br2 (fun _ -> ()));
  let payr = Bus.publish br2 d (obj [("sessionID", str "r")]) in
  pi "bus.raise-fresh-seq" (Option.get payr.Bus.durable).Bus.seq

let loc dir ws = { Bus.Routing.directory = dir; workspace_id = ws }
let loc_json dir ws =
  obj (("directory", str dir) :: (match ws with Some w -> [("workspaceID", str w)] | None -> []))

let routing_probe () =
  let module R = Bus.Routing in
  let show_scopes l scopes =
    p l (String.concat ";" (List.map (function
      | None -> "*"
      | Some (x : R.location) -> x.directory ^ "/" ^ Option.value x.workspace_id ~default:"-") scopes)) in
  let t = R.create () in
  let sub_a = R.subscribe ~scope:(loc "/a" None) t in
  let sub_b = R.subscribe ~scope:(loc "/b" (Some "w1")) t in
  let sub_all = R.subscribe t in
  let sub_types = R.subscribe ~types:["session.created"; "ping"] t in
  let heard = ref [] in
  R.listen t (fun ev -> heard := ev.R.id :: !heard);
  let dump l =
    let ids sub = String.concat "," (List.map (fun ev -> ev.R.id ^ ":" ^ ev.R.type_) (R.received sub)) in
    p (l ^ ".a") (ids sub_a); p (l ^ ".b") (ids sub_b);
    p (l ^ ".all") (ids sub_all); p (l ^ ".types") (ids sub_types) in
  let ev1 = R.publish t ~type_:"session.created"
      (obj [("sessionID", str "s1"); ("location", loc_json "/a" None)]) in
  p "route.ev1-id" ev1.R.id; dump "route.created";
  let ev2 = R.publish t ~type_:"session.updated" (obj [("sessionID", str "s1")]) in
  p "route.ev2-id" ev2.R.id; dump "route.updated";
  let ev3 = R.publish t ~id:"custom" ~type_:"ping" (obj []) in
  p "route.ev3-id" ev3.R.id;
  let ev4 = R.publish t ~type_:"ping" (obj []) in
  p "route.ev4-id-after-custom" ev4.R.id; dump "route.ping";
  (* moved: old /a -> /b w1 *)
  ignore (R.publish t ~type_:"session.moved"
    (obj [("sessionID", str "s1"); ("location", loc_json "/b" (Some "w1"))]));
  dump "route.moved";
  ignore (R.publish t ~type_:"session.updated" (obj [("sessionID", str "s1")]));
  dump "route.after-move";
  (* forked through parent owner /b w1 *)
  ignore (R.publish t ~type_:"session.forked"
    (obj [("sessionID", str "s2"); ("parentID", str "s1")]));
  dump "route.forked";
  ignore (R.publish t ~type_:"session.updated" (obj [("sessionID", str "s2")]));
  dump "route.fork-child";
  (* deleted delivers to owner then releases *)
  ignore (R.publish t ~type_:"session.deleted" (obj [("sessionID", str "s1")]));
  dump "route.deleted";
  ignore (R.publish t ~type_:"session.updated" (obj [("sessionID", str "s1")]));
  dump "route.after-delete";
  p "route.heard" (String.concat "," (List.rev !heard));
  (* scopes_of via route *)
  let t2 = R.create () in
  R.seed t2 "s1" (loc "/a" None);
  show_scopes "scope.explicit" (R.route ~location:(loc "/x" None) t2 ~type_:"session.updated" (obj [("sessionID", str "s1")]));
  show_scopes "scope.explicit-moved" (R.route ~location:(loc "/x" None) t2 ~type_:"session.moved"
    (obj [("sessionID", str "s1"); ("location", loc_json "/y" None)]));
  show_scopes "scope.explicit-moved-same" (R.route ~location:(loc "/y" None) t2 ~type_:"session.moved"
    (obj [("sessionID", str "s1"); ("location", loc_json "/y" None)]));
  show_scopes "scope.explicit-moved-noloc" (R.route ~location:(loc "/x" None) t2 ~type_:"session.moved" (obj [("sessionID", str "s1")]));
  show_scopes "scope.non-session" (R.route t2 ~type_:"ping" (obj [("sessionID", str "s1")]));
  show_scopes "scope.session-bare" (R.route t2 ~type_:"session" (obj [("sessionID", str "s1")]));
  show_scopes "scope.session-dot" (R.route t2 ~type_:"session." (obj [("sessionID", str "s1")]));
  show_scopes "scope.sessionx" (R.route t2 ~type_:"sessionx.y" (obj [("sessionID", str "s1")]));
  show_scopes "scope.created-noloc" (R.route t2 ~type_:"session.created" (obj [("sessionID", str "s9")]));
  show_scopes "scope.created-badloc" (R.route t2 ~type_:"session.created"
    (obj [("sessionID", str "s9"); ("location", obj [("workspaceID", str "w")])]));
  show_scopes "scope.created-ws-nonstring" (R.route t2 ~type_:"session.created"
    (obj [("sessionID", str "s9"); ("location", obj [("directory", str "/d"); ("workspaceID", Json.Number "1")])]));
  show_scopes "scope.moved-noowner" (R.route t2 ~type_:"session.moved"
    (obj [("sessionID", str "ghost"); ("location", loc_json "/z" None)]));
  show_scopes "scope.moved-nodest" (R.route t2 ~type_:"session.moved" (obj [("sessionID", str "s1")]));
  show_scopes "scope.moved-neither" (R.route t2 ~type_:"session.moved" (obj [("sessionID", str "ghost2")]));
  show_scopes "scope.moved-same" (R.route t2 ~type_:"session.moved"
    (obj [("sessionID", str "s1"); ("location", loc_json "/a" None)]));
  show_scopes "scope.forked-noparent" (R.route t2 ~type_:"session.forked"
    (obj [("sessionID", str "s3"); ("parentID", str "ghost")]));
  show_scopes "scope.unknown-session" (R.route t2 ~type_:"session.updated" (obj [("sessionID", str "ghost")]));
  show_scopes "scope.no-sessionid" (R.route t2 ~type_:"session.updated" (obj []));
  (* route applies transition *)
  ignore (R.route t2 ~type_:"session.created" (obj [("sessionID", str "s7"); ("location", loc_json "/c" None)]));
  show_scopes "scope.after-route-created" (R.route t2 ~type_:"session.updated" (obj [("sessionID", str "s7")]));
  (* scope_matches *)
  pb "match.none-sub" (R.scope_matches [Some (loc "/a" None)] None);
  pb "match.broadcast" (R.scope_matches [None] (Some (loc "/a" None)));
  pb "match.hit" (R.scope_matches [Some (loc "/b" None); Some (loc "/a" None)] (Some (loc "/a" None)));
  pb "match.miss" (R.scope_matches [Some (loc "/b" None)] (Some (loc "/a" None)));
  pb "match.empty" (R.scope_matches [] (Some (loc "/a" None)));
  pb "match.ws-diff" (R.scope_matches [Some (loc "/a" (Some "w"))] (Some (loc "/a" None)));
  (* replay *)
  let t3 = R.create () in
  let sub3 = R.subscribe ~scope:(loc "/a" None) t3 in
  let r1 = R.replay t3 ~id:"r1" ~type_:"session.created"
      (obj [("sessionID", str "s1"); ("location", loc_json "/a" None)]) in
  p "replay.silent-id" r1.R.id;
  pb "replay.silent-loc-none" (r1.R.location = None);
  pi "replay.silent-queue" (List.length (R.received sub3));
  ignore (R.publish t3 ~type_:"session.updated" (obj [("sessionID", str "s1")]));
  pi "replay.owner-claimed" (List.length (R.received sub3));
  ignore (R.replay t3 ~id:"r2" ~type_:"session.forked"
    (obj [("sessionID", str "s2"); ("parentID", str "s1")]));
  ignore (R.publish t3 ~type_:"session.updated" (obj [("sessionID", str "s2")]));
  pi "replay.fork-not-claimed" (List.length (R.received sub3));
  ignore (R.replay t3 ~id:"r3" ~type_:"session.moved"
    (obj [("sessionID", str "s1"); ("location", loc_json "/b" None)]));
  ignore (R.publish t3 ~type_:"session.updated" (obj [("sessionID", str "s1")]));
  pi "replay.moved-away" (List.length (R.received sub3));
  ignore (R.replay ~publish_event:true t3 ~id:"r4" ~type_:"session.created"
    (obj [("sessionID", str "s5"); ("location", loc_json "/a" None)]));
  pi "replay.publish-queue" (List.length (R.received sub3));
  let ev_next = R.publish t3 ~type_:"ping" (obj []) in
  p "replay.next-id" ev_next.R.id;
  ignore (R.replay t3 ~id:"r5" ~type_:"session.deleted" (obj [("sessionID", str "s5")]));
  ignore (R.publish t3 ~type_:"session.updated" (obj [("sessionID", str "s5")]));
  pi "replay.deleted-broadcast" (List.length (R.received sub3));
  let all3 = R.publish_all t3 [("ping", obj []); ("session.updated", obj [("sessionID", str "s5")])] in
  p "route.publish-all-ids" (String.concat "," (List.map (fun ev -> ev.R.id) all3))

let blob_probe () =
  pb "blob.is-hash-ok" (Session_blob.is_hash (String.make 64 'a'));
  pb "blob.is-hash-upper" (Session_blob.is_hash (String.make 64 'A'));
  pb "blob.is-hash-short" (Session_blob.is_hash (String.make 63 'a'));
  pb "blob.is-hash-g" (Session_blob.is_hash (String.make 64 'g'));
  let h = Session_blob.hash_of_bytes "hello" in
  p "blob.hash-hello" h;
  p "blob.ref" (Session_blob.ref_of_hash h);
  p "blob.hash-of-ref" (Option.value (Session_blob.hash_of_ref ("media:" ^ h)) ~default:"-");
  p "blob.hash-of-ref-bad" (Option.value (Session_blob.hash_of_ref "media:xyz") ~default:"-");
  p "blob.hash-of-ref-nocolon" (Option.value (Session_blob.hash_of_ref ("media" ^ h)) ~default:"-");
  p "blob.hash-of-ref-extra" (Option.value (Session_blob.hash_of_ref ("media:" ^ h ^ "a")) ~default:"-");
  p "blob.b64" (Mime.base64_decode "aGVsbG8=");
  p "blob.b64-nopad" (Mime.base64_decode "aGVsbG8");
  p "blob.b64-rem2" (Mime.base64_decode "aGk");
  p "blob.b64-rem1" (Mime.base64_decode "a");
  p "blob.b64-invalid" (Mime.base64_decode "a!VsbG8=");
  p "blob.b64-pad-mid" (Mime.base64_decode "aG==aGk=");
  p "blob.b64-empty" (Mime.base64_decode "");
  p "blob.b64-ws" (Mime.base64_decode "aGVs bG8=");
  pb "blob.valid-b64" (Mime.is_valid_base64 "aGVsbG8=");
  pb "blob.valid-b64-ws" (Mime.is_valid_base64 "aGVs bG8=");
  pb "blob.valid-b64-empty" (Mime.is_valid_base64 "");
  pb "blob.valid-b64-pad3" (Mime.is_valid_base64 "a===");
  pb "blob.valid-b64-len5" (Mime.is_valid_base64 "aGVsb");
  let base = { Message.id = "m1"; metadata = None; time_created = 1L } in
  let file mime data extra =
    Message.Object (("mime", Message.String mime) :: ("data", Message.String data) :: extra) in
  let user files = Message.User { base; text = "t"; files = Some files; agents = None; skills = None } in
  let show_split l msg =
    let stored, blobs = Session_blob.split msg in
    p (l ^ ".stored") (Message_json.to_string stored);
    List.iteri (fun i (b : Session_blob.blob) ->
      p (Printf.sprintf "%s.blob%d" l i)
        (b.hash ^ "|" ^ b.mime ^ "|" ^ Option.value b.name ~default:"-" ^ "|" ^ hex b.bytes)) blobs;
    pi (l ^ ".nblobs") (List.length blobs);
    List.iteri (fun i (hash, mime, name) ->
      p (Printf.sprintf "%s.ref%d" l i) (hash ^ "|" ^ mime ^ "|" ^ Option.value name ~default:"-"))
      (Session_blob.refs_of stored) in
  show_split "split.user" (user [
    file "image/png" "aGVsbG8=" [("name", Message.String "x.png"); ("uri", Message.String "old")];
    file "text/plain" "aGVsbG8=" [];
    file "application/x-directory" "aGVsbG8=" [];
    file "image/png" "aGVsbG8=" [("name", Message.String "dup.png")];
    file "image/jpeg" "d29ybGQ=" [];
    Message.Object [("mime", Message.String "image/png")];
    Message.Object [("data", Message.String "aGVsbG8=")];
    Message.String "notafile";
  ]);
  show_split "split.user-nofiles" (Message.User { base; text = "t"; files = None; agents = None; skills = None });
  show_split "split.user-empty" (user []);
  let tool state = Message.Assistant {
    base; agent = "a"; model = { Message.id = "m"; providerID = "p"; variant = None };
    credentialID = None;
    content = [Message.Tool { id = "t1"; name = "read"; executed = None; native = None;
      state; time_created = 1L; time_ran = None; time_completed = None }];
    snapshot = None; finish = None; rawFinish = None; native = None; cost = None;
    tokens = None; error = None; retry = None; time_first_token = None;
    time_streamed = None; time_completed = None } in
  let tf uri mime name = Message.ToolFile { uri; mime; name } in
  show_split "split.tool-completed" (tool (Message.Completed {
    input = []; metadata = None; content = [
      tf "data:image/png;base64,aGVsbG8=" "image/png" (Some "a.png");
      tf "data:text/plain;base64,aGVsbG8=" "text/plain" None;
      tf "data:image/png;base64,d29ybGQ=" "image/png" None;
      tf "https://x/y.png" "image/png" None;
      Message.ToolText { text = "hi" };
    ]}));
  show_split "split.tool-error" (tool (Message.Error {
    input = []; metadata = None;
    error = { Message.type_ = "E"; message = "m"; status = None; retryAfterMs = None };
    content = Some [tf "data:;base64,aGVsbG8=" "image/gif" None] }));
  show_split "split.tool-error-none" (tool (Message.Error {
    input = []; metadata = None;
    error = { Message.type_ = "E"; message = "m"; status = None; retryAfterMs = None }; content = None }));
  show_split "split.tool-streaming" (tool (Message.Streaming { input = "{}" }));
  show_split "split.system" (Message.System { base; text = "s"; description = None });
  (* data_uri_payload edges via tool split *)
  List.iteri (fun i uri ->
    show_split (Printf.sprintf "split.uri%d" i)
      (tool (Message.Completed { input = []; metadata = None;
        content = [tf uri "image/png" None] })))
    [ "data:image/png;BASE64,aGVsbG8="; "data:image/png;base64;charset=utf-8,aGVsbG8=";
      "data:;base64,"; "data:base64,aGVsbG8="; "data:,aGVsbG8=";
      "data:image/png;base64,aGVs,bG8="; "DATA:image/png;base64,aGVsbG8=";
      "data:image/png;base64" ];
  (* refs_of on hand-built stored *)
  let stored_user = user [
    Message.Object [("uri", Message.String ("media:" ^ h)); ("mime", Message.String "image/png");
                    ("name", Message.String "n")];
    Message.Object [("uri", Message.String ("media:" ^ h)); ("mime", Message.String "image/jpeg")];
    Message.Object [("uri", Message.String "media:bad"); ("mime", Message.String "image/png")];
    Message.Object [("uri", Message.String ("media:" ^ h))];
  ] in
  List.iteri (fun i (hash, mime, name) ->
    p (Printf.sprintf "refs.hand%d" i) (hash ^ "|" ^ mime ^ "|" ^ Option.value name ~default:"-"))
    (Session_blob.refs_of stored_user)

let stage_probe () =
  let dir = "/tmp/xhj_rattle22_fix/blobs" in
  let blob = { Session_blob.hash = Session_blob.hash_of_bytes "hello";
               bytes = "hello"; mime = "image/png"; name = None } in
  (match Session_blob.stage ~blob_dir:dir blob with
   | Ok () -> p "stage.first" "ok" | Error m -> p "stage.first" ("err:" ^ m));
  let target = Filename.concat dir blob.hash in
  pi "stage.mode" ((Unix.stat target).Unix.st_perm);
  pi "stage.dir-mode" ((Unix.stat dir).Unix.st_perm);
  pi "stage.parent-mode" ((Unix.stat "/tmp/xhj_rattle22_fix").Unix.st_perm);
  let ic = open_in_bin target in
  let content = really_input_string ic (in_channel_length ic) in
  close_in ic; p "stage.content" content;
  (match Session_blob.stage ~blob_dir:dir blob with
   | Ok () -> p "stage.again" "ok" | Error m -> p "stage.again" ("err:" ^ m));
  pi "stage.mode-again" ((Unix.stat target).Unix.st_perm);
  p "stage.dir-listing" (String.concat "," (Array.to_list (Sys.readdir dir)));
  (* existing target with wrong bytes: kept, chmodded *)
  let blob2 = { blob with hash = Session_blob.hash_of_bytes "world"; bytes = "world" } in
  let target2 = Filename.concat dir blob2.hash in
  let oc = open_out_bin target2 in output_string oc "WRONG"; close_out oc;
  Unix.chmod target2 0o644;
  (match Session_blob.stage ~blob_dir:dir blob2 with
   | Ok () -> p "stage.existing" "ok" | Error m -> p "stage.existing" ("err:" ^ m));
  let ic = open_in_bin target2 in
  let content2 = really_input_string ic (in_channel_length ic) in
  close_in ic; p "stage.existing-content" content2;
  pi "stage.existing-mode" ((Unix.stat target2).Unix.st_perm);
  (* blob_dir is a file *)
  let file_dir = "/tmp/xhj_rattle22_fix/afile" in
  let oc = open_out_bin file_dir in output_string oc "x"; close_out oc;
  (match Session_blob.stage ~blob_dir:(file_dir ^ "/sub") blob with
   | Ok () -> p "stage.under-file" "ok" | Error m -> p "stage.under-file" ("err:" ^ m));
  (match Session_blob.stage ~blob_dir:file_dir blob with
   | Ok () -> p "stage.dir-is-file" "ok" | Error m -> p "stage.dir-is-file" ("err:" ^ m));
  (* stage_all short-circuit: second blob bad dir impossible; use hash with slash *)
  let bad = { blob with hash = "no/such/hash" } in
  (match Session_blob.stage_all ~blob_dir:dir [blob; bad; blob2] with
   | Ok () -> p "stage.all" "ok" | Error m -> p "stage.all" ("err:" ^ m));
  p "stage.dir-listing2" (String.concat "," (Array.to_list (Sys.readdir dir)));
  (* externalize disabled / enabled *)
  let base = { Message.id = "m1"; metadata = None; time_created = 1L } in
  let msg = Message.User { base; text = "t"; agents = None; skills = None;
    files = Some [Message.Object [("mime", Message.String "image/png");
                                   ("data", Message.String "aGVsbG8=")]] } in
  (match Session_blob.externalize ~enabled:false ~blob_dir:"/nonexistent/x" msg with
   | Ok (stored, blobs) -> p "ext.disabled" (Message_json.to_string stored);
       pi "ext.disabled-blobs" (List.length blobs)
   | Error m -> p "ext.disabled" ("err:" ^ m));
  (match Session_blob.externalize ~enabled:true ~blob_dir:dir msg with
   | Ok (stored, blobs) -> p "ext.enabled" (Message_json.to_string stored);
       pi "ext.enabled-blobs" (List.length blobs)
   | Error m -> p "ext.enabled" ("err:" ^ m));
  (match Session_blob.externalize ~enabled:true ~blob_dir:(file_dir ^ "/sub") msg with
   | Ok _ -> p "ext.enabled-baddir" "ok"
   | Error m -> p "ext.enabled-baddir" ("err:" ^ m))

let fs_probe () =
  List.iteri (fun i files ->
    p (Printf.sprintf "fs.dirs%d" i) (String.concat "," (Fs_search.directories_of files)))
    [ []; ["a.txt"]; ["a/b.txt"; "a/c/d.txt"; "a/b/e.txt"; "x.txt"; "/abs.txt"; "a//b.txt"; "trailing/"] ];
  List.iteri (fun i q -> p (Printf.sprintf "fs.trim%d" i) (Fs_search.trim q))
    [ ""; "  a b  "; "\t\tx\t"; " \t "; "a"; "\n a \n" ];
  let scores = [
    ("", "a.txt"); ("main", "src/main.ml"); ("main", "src/Main.ml");
    ("main", ".gitignore"); ("mn", "src/main.ml"); ("xyz", "src/main.ml");
    ("abc", "aXbXc"); ("abc", "acb"); ("ab", "ba"); ("a", "a");
    ("a", "ba"); ("a", "b/a"); ("foo", "src/foo_bar.ml");
    ("foobar", "src/fooBar.ml"); ("fb", "src/fooBar.ml");
    ("test", "test/test_serve.ml"); ("serve", "test/test_serve.ml");
    ("longquery", "lq"); ("aaa", "aaaaaa"); ("Main", "src/main.ml");
    ("MAIN", "src/main.ml"); (".git", ".gitignore"); ("git", ".gitignore");
    ("a/b", "a/b/c.txt"); ("deep", "a/b/c/d/e/deep.txt");
    ("x", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaax");
  ] in
  List.iteri (fun i (q, path) ->
    match Fs_search.fff_score q path with
    | Some s -> pi (Printf.sprintf "fs.score%d" i) s
    | None -> p (Printf.sprintf "fs.score%d" i) "none") scores;
  (* env gates *)
  Unix.putenv "OPENCODE_DISABLE_FFF" "";
  pb "fs.fff-empty-env" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "OPENCODE_DISABLE_FFF" "0";
  pb "fs.fff-zero" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "OPENCODE_DISABLE_FFF" "false";
  pb "fs.fff-false" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "OPENCODE_DISABLE_FFF" "TRUE";
  pb "fs.fff-TRUE" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "OPENCODE_DISABLE_FFF" "1";
  pb "fs.fff-one" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "OPENCODE_DISABLE_FFF" "yes";
  pb "fs.fff-yes" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "OPENCODE_DISABLE_FFF" " true";
  pb "fs.fff-space-true" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "OPENCODE_DISABLE_FFF" "0";
  pb "fs.fff-nogit" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/plain");
  Unix.putenv "HOME" "/tmp/xhj_rattle22_fix/tree";
  pb "fs.fff-home" (Fs_search.fff_enabled ~directory:"/tmp/xhj_rattle22_fix/tree");
  Unix.putenv "HOME" "/root";
  (* find: fff tree *)
  let show_find l ~directory ~query ~kind ~limit =
    let entries = Fs_search.find ~directory ~query ~kind ~limit in
    p l (String.concat "," (List.map (fun (e : Fs_search.entry) -> e.path ^ ":" ^ e.kind) entries)) in
  show_find "find.fff-empty" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"" ~kind:None ~limit:100;
  show_find "find.fff-empty-file" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"" ~kind:(Some "file") ~limit:100;
  show_find "find.fff-empty-dir" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"  " ~kind:(Some "directory") ~limit:100;
  show_find "find.fff-empty-limit3" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"" ~kind:None ~limit:3;
  show_find "find.fff-empty-limit0" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"" ~kind:None ~limit:0;
  show_find "find.fff-main" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"main" ~kind:None ~limit:100;
  show_find "find.fff-main-trim" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"  main\t" ~kind:None ~limit:100;
  show_find "find.fff-kind-bogus" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"main" ~kind:(Some "bogus") ~limit:100;
  show_find "find.fff-limit-neg" ~directory:"/tmp/xhj_rattle22_fix/tree" ~query:"main" ~kind:None ~limit:(-1);
  (* plain tree: ripgrep layer over walk *)
  show_find "find.plain-empty" ~directory:"/tmp/xhj_rattle22_fix/plain" ~query:"" ~kind:None ~limit:100;
  show_find "find.plain-main" ~directory:"/tmp/xhj_rattle22_fix/plain" ~query:"main" ~kind:None ~limit:100;
  show_find "find.plain-main-file" ~directory:"/tmp/xhj_rattle22_fix/plain" ~query:"main" ~kind:(Some "file") ~limit:100;
  show_find "find.plain-space" ~directory:"/tmp/xhj_rattle22_fix/plain" ~query:" " ~kind:None ~limit:100;
  (* cache: add file, index within 10s unchanged *)
  let oc = open_out_bin "/tmp/xhj_rattle22_fix/plain/newfile.txt" in
  output_string oc "n"; close_out oc;
  show_find "find.plain-cached" ~directory:"/tmp/xhj_rattle22_fix/plain" ~query:"newfile" ~kind:None ~limit:100;
  (* rg seam *)
  Tool_glob.rg_present := true;
  Tool_glob.rg_result := Ok { Tool_glob.lines = ["rg/a.txt"; "rg/b.txt"]; code = 0; stderr = ""; timed_out = false };
  show_find "find.rg-ok" ~directory:"/tmp/xhj_rattle22_fix/rgtree" ~query:"a" ~kind:None ~limit:100;
  p "find.rg-calls" (String.concat ";" (List.map (fun (cwd, args, max_items) ->
    cwd ^ "|" ^ String.concat " " args ^ "|" ^ string_of_int max_items) (List.rev !Tool_glob.rg_calls)));
  Tool_glob.rg_result := Ok { Tool_glob.lines = ["rg/c.txt"]; code = 2; stderr = "e"; timed_out = false };
  show_find "find.rg-code2-lines" ~directory:"/tmp/xhj_rattle22_fix/rgtree2" ~query:"c" ~kind:None ~limit:100;
  Tool_glob.rg_result := Ok { Tool_glob.lines = []; code = 1; stderr = ""; timed_out = false };
  show_find "find.rg-code1-empty" ~directory:"/tmp/xhj_rattle22_fix/rgtree3" ~query:"c" ~kind:None ~limit:100;
  Tool_glob.rg_result := Error "boom";
  show_find "find.rg-error-walk" ~directory:"/tmp/xhj_rattle22_fix/rgtree4" ~query:"walk" ~kind:None ~limit:100;
  Tool_glob.rg_present := false

let () =
  bus_probe ();
  routing_probe ();
  blob_probe ();
  stage_probe ();
  fs_probe ()
