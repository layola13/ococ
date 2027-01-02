(* Slice18 probe: media_limit + Mime.essence + media_limit_wire
   oracle semantics, pinned before the Rattle port. Oracle copies
   in this dir: json/message/mime/media_limit/media_limit_wire.
   Big payloads are String.make lengths (media_bytes only reads
   lengths), serial, one scenario at a time. *)

module ML = Media_limit
module W = Media_limit_wire

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let kinds_s ks = String.concat "," (List.map ML.kind_name ks)

let opt_i = function None -> "None" | Some n -> string_of_int n

let parse_cases =
  [
    (* pattern 1: max *)
    "max 3 images";
    "maximum 3 images";
    "MAX 3 IMAGES";
    "max:3";
    "max: 3 images";
    "max (3 images";
    "max(3";
    "max allowed 3";
    "max allowed images 3";
    "max allowed number of images is 3";
    "max number of images 3";
    "max images 3";
    "max images: 3";
    "max images for model gpt-4o is 3";
    "max for model x 3";
    "max of 3";
    "max is 3";
    "max of images 3";
    "max is images 3";
    "maximal 3";
    "xmax 3 images";
    "_max 3 images";
    "max3 images";
    "max 3images";
    "max 0 images";
    "max 0007 images";
    "max 99999999999999999999999 images";
    "max 4611686018427387903 images";
    "max 4611686018427387904 images";
    "max 3.5 images";
    "max\t\n 3 images";
    "max\x0b3 images";
    "max one image";
    "maximum allowed number of documents: 2";
    (* pattern 2: at most *)
    "at most 3 images";
    "at most 3 new images";
    "at most 3 image(s)";
    "at most 3 imagesx";
    "at most 3  images";
    "AT MOST 3 IMAGES";
    "at most one image";
    "at most 3 pdf";
    "at most 3 document";
    "at most 3 audios";
    (* pattern 3: > *)
    "images > 3";
    "10 > 3";
    "pages > 3";
    "page>3";
    "image>3";
    "3>2 images";
    "a > 3";
    "images >> 3";
    "10 images > 5";
    "images > 03";
    "videos>2";
    (* pattern 4: limit *)
    "limit of 3";
    "limit (3";
    "limit(3";
    "limit 3";
    "limits of 3";
    "limit of of 3";
    "limit of 3 images";
    (* pattern 5: may include *)
    "may include one image";
    "may include One image";
    "may include 2 images";
    "may include one images";
    "may include 12 documents";
    "may include 1 image per message";
    "one image";
    (* priority: pattern order beats position *)
    "limit of 9, max 3 images";
    "at most 8 images, max 3";
    "may include 2 images; at most 5 images";
    "images > 9, limit of 4";
    (* kinds *)
    "images and pdfs";
    "pdfs and images";
    "too_many_images";
    "too_many_pdfs too_many_videos too_many_audios";
    "too many images";
    "documentation";
    "documents";
    "image";
    "hello";
    "";
    "max";
    "audio video pdf image";
    "max 3 images per turn";
    "max 3 images per turns";
  ]

let () =
  List.iteri
    (fun i msg ->
      let ks, mx = ML.parse_media_count_limit msg in
      Printf.printf "parse %d [%s] max=%s msg=%s\n" i (kinds_s ks)
        (opt_i mx) (hex msg))
    parse_cases

let essence_cases =
  [
    "Image/PNG; charset=x";
    " text/html ; a=b";
    "\timage/png\r\n";
    "\x0bimage/png";
    "image/png\x0c";
    "";
    ";";
    " ; ";
    "IMAGE/PDF";
    "application/pdf;name=x";
    "image /png";
    "image/png; ";
    "  ";
    "\xC3\x84BC/x";
  ]

let () =
  List.iteri
    (fun i m ->
      Printf.printf "essence %d %s -> %s\n" i (hex m) (hex (Mime.essence m)))
    essence_cases

let () =
  List.iter
    (fun m ->
      Printf.printf "kind %s media=%s modality=%s\n" (hex m)
        (match ML.media_kind m with
         | None -> "None"
         | Some k -> ML.kind_name k)
        (match ML.mime_to_modality m with
         | None -> "None"
         | Some k -> ML.kind_name k))
    [
      "image/png;x";
      "IMAGE/PNG";
      "application/pdf";
      "application/pdfx";
      "application/pdf;x";
      "image";
      "image/";
      "audio/mpeg";
      "video/mp4";
      "text/plain";
      "";
      " image/png ";
    ]

let () =
  List.iter
    (fun (mime, name) ->
      Printf.printf "note %s %s -> %s\n" mime
        (match name with None -> "None" | Some n -> hex n)
        (hex (ML.removed_note ~mime ~name)))
    [
      ("image/png", Some "a.png");
      ("image/png", None);
      ("application/pdf", Some "doc.pdf");
      ("application/pdf", None);
      ("video/mp4", Some "");
      ("audio/mpeg", None);
      ("text/plain", Some "x.txt");
      ("text/plain", None);
      ("IMAGE/PNG; x=1", None);
    ]

let () =
  List.iter
    (fun n ->
      Printf.printf "bytes len=%d base64=%d bytes=%d remote=%d\n" n
        (ML.media_bytes (ML.Base64 (String.make n 'a')))
        (ML.media_bytes (ML.Bytes (String.make n 'a')))
        (ML.media_bytes ML.Remote))
    [ 0; 1; 2; 3; 4; 5; 6; 7; 100 ]

(* --- measure / bound --- *)

let mib n = String.make (n * 1024 * 1024) 'a'

let img_mib n : ML.part =
  ML.Media { mime = "image/png"; name = None; source = ML.Base64 (mib n) }

let img_remote : ML.part =
  ML.Media { mime = "image/png"; name = Some "r.png"; source = ML.Remote }

let media_part mime size : ML.part =
  ML.Media { mime; name = None; source = ML.Base64 (String.make size 'a') }

let msg role content : ML.message = { role; content }

let part_s = function
  | ML.Text t -> "T:" ^ t
  | ML.Media { mime; name; source } ->
      Printf.sprintf "M:%s:%d:%s" mime (ML.media_bytes source)
        (match name with None -> "-" | Some n -> n)
  | ML.Tool_result items ->
      "R["
      ^ String.concat ","
          (List.map
             (function
               | ML.Tool_text t -> "t:" ^ t
               | ML.Tool_file { uri; mime; name } ->
                   Printf.sprintf "f:%s:%s:%s" mime
                     (if String.length uri < 60 then uri
                      else "len" ^ string_of_int (String.length uri))
                     (match name with None -> "-" | Some n -> n))
             items)
      ^ "]"

let msgs_s ms =
  String.concat " | "
    (List.map
       (fun (m : ML.message) ->
         m.role ^ "[" ^ String.concat "," (List.map part_s m.content) ^ "]")
       ms)

let show_bound label overrides ms =
  let counts, bytes = ML.measure_media ms in
  Printf.printf "%s measure i=%d p=%d v=%d a=%d bytes=%d\n" label counts.image
    counts.pdf counts.video counts.audio bytes;
  Printf.printf "%s bound %s\n" label
    (msgs_s (ML.bound_media ms overrides))

let win trigger target : ML.window = { trigger; target }

let () =
  show_bound "b_empty" None [];
  show_bound "b_img_25" None [ msg "user" [ img_mib 25 ] ];
  show_bound "b_img_26" None [ msg "user" [ img_mib 26 ] ];
  show_bound "b_img_10x3" None [ msg "user" [ img_mib 10; img_mib 10; img_mib 10 ] ];
  show_bound "b_img_15_10" None [ msg "user" [ img_mib 15; img_mib 10 ] ];
  show_bound "b_img_15_11" None [ msg "user" [ img_mib 15; img_mib 11 ] ];
  show_bound "b_remote_prefix" None
    [ msg "user" [ img_remote; img_mib 10; img_mib 10; img_mib 10 ] ];
  show_bound "b_system_user" None
    [ msg "system" [ img_mib 20 ]; msg "user" [ img_mib 20 ] ];
  show_bound "b_user_system_user" None
    [ msg "user" [ img_mib 10 ]; msg "system" [ img_mib 20 ];
      msg "user" [ img_mib 10 ] ];
  show_bound "b_audio5" None
    [ msg "user" (List.init 5 (fun _ -> media_part "audio/mpeg" 10)) ];
  show_bound "b_video3x25" None
    [ msg "user"
        [ media_part "video/mp4" (25 * 1024 * 1024);
          media_part "video/mp4" (25 * 1024 * 1024);
          media_part "video/mp4" (25 * 1024 * 1024) ] ];
  show_bound "b_av_mix" None
    [ msg "user"
        (List.init 3 (fun _ -> media_part "audio/mpeg" 10)
        @ List.init 3 (fun _ -> media_part "video/mp4" 10)) ];
  show_bound "b_pdf30" None
    [ msg "user" [ media_part "application/pdf" (30 * 1024 * 1024) ] ];
  show_bound "b_unknown" None
    [ msg "user" [ media_part "text/plain" (30 * 1024 * 1024); img_mib 1 ] ];
  show_bound "b_toolfile" None
    [ msg "assistant"
        [ ML.Tool_result
            [ ML.Tool_text "hi";
              ML.Tool_file
                { uri = "data:image/png;base64," ^ mib 20;
                  mime = "image/png"; name = Some "t.png" };
              ML.Tool_file
                { uri = "https://x/y.png"; mime = "image/png"; name = None } ]
        ];
      msg "user" [ img_mib 10 ] ];
  (* overrides *)
  show_bound "b_ov_count" (Some { ML.counts = [ (ML.Image, win 2 1) ];
                                  total_bytes = None })
    [ msg "user" [ media_part "image/png" 5; media_part "image/png" 5;
                   media_part "image/png" 5 ] ];
  show_bound "b_ov_count0" (Some { ML.counts = [ (ML.Image, win 0 0) ];
                                   total_bytes = None })
    [ msg "user" [ img_remote; media_part "image/png" 5 ] ];
  show_bound "b_ov_total" (Some { ML.counts = [];
                                  total_bytes = Some (win 10 5) })
    [ msg "user" [ media_part "image/png" 4; media_part "application/pdf" 4;
                   media_part "text/plain" 100; media_part "audio/mpeg" 4 ] ];
  show_bound "b_ov_dup" (Some { ML.counts = [ (ML.Image, win 1 1);
                                              (ML.Image, win 0 0) ];
                                total_bytes = None })
    [ msg "user" [ media_part "image/png" 5; media_part "image/png" 5 ] ];
  show_bound "b_ov_remote_total"
    (Some { ML.counts = []; total_bytes = Some (win 10 5) })
    [ msg "user" [ img_remote; media_part "image/png" 8;
                   media_part "image/png" 8 ] ];
  show_bound "b_measure_roles" None
    [ msg "system" [ img_mib 1 ];
      msg "assistant"
        [ ML.Tool_result
            [ ML.Tool_file { uri = "data:application/pdf;base64,AAAA";
                             mime = "application/pdf"; name = None };
              ML.Tool_file { uri = "file:///x.pdf";
                             mime = "application/pdf"; name = None };
              ML.Tool_file { uri = "datax"; mime = "video/mp4"; name = None };
              ML.Tool_text "t" ] ];
      msg "user" [ ML.Text "x"; media_part "audio/mpeg" 7 ] ]

(* --- to_window / merge_counts / next_cap --- *)

let () =
  List.iter
    (fun t ->
      let w = ML.to_window t in
      Printf.printf "window %d -> %d/%d\n" t w.trigger w.target)
    [ -5; 0; 1; 2; 3; 4; 5; 100; 101; max_int; max_int - 1; 4611686018427387903 ]

let counts_s = function
  | None -> "None"
  | Some cs ->
      "["
      ^ String.concat ","
          (List.map
             (fun (k, (w : ML.window)) ->
               Printf.sprintf "%s:%d/%d" (ML.kind_name k) w.trigger w.target)
             cs)
      ^ "]"

let () =
  let img t = (ML.Image, win t t) and pdf t = (ML.Pdf, win t t) in
  List.iteri
    (fun i (r, s) ->
      Printf.printf "merge %d %s + %s = %s\n" i (counts_s r) (counts_s s)
        (counts_s (ML.merge_counts r s)))
    [
      (None, None);
      (None, Some [ img 3 ]);
      (Some [ img 3 ], None);
      (Some [ img 5 ], Some [ img 3 ]);
      (Some [ img 3 ], Some [ img 5 ]);
      (Some [ img 3 ], Some [ img 3 ]);
      (Some [ img 5; pdf 9 ], Some [ pdf 4; img 6 ]);
      (Some [], Some [ img 3 ]);
      (Some [ img 3 ], Some []);
    ]

let () =
  List.iter
    (fun (count, mx, prev) ->
      Printf.printf "next count=%d max=%s prev=%d -> %s\n" count (opt_i mx)
        prev
        (match ML.next_cap ~count ~max:mx ~prev with
         | None -> "None"
         | Some ML.Reuse -> "Reuse"
         | Some (ML.Explicit n) -> "Explicit " ^ string_of_int n
         | Some (ML.Halved n) -> "Halved " ^ string_of_int n))
    [
      (10, Some 3, max_int);
      (10, Some 5, 3);
      (10, Some 3, 3);
      (10, Some 10, max_int);
      (10, None, max_int);
      (10, None, 4);
      (10, None, 20);
      (10, None, 21);
      (1, None, max_int);
      (1, Some 0, 5);
      (1, Some 0, 0);
      (0, Some 0, 5);
      (2, None, max_int);
      (3, None, max_int);
      (10, Some 0, max_int);
      (10, Some 12, 8);
      (10, Some 8, 12);
      (5, Some 5, 5);
      (5, None, 5);
      (5, None, 4);
      (5, None, 10);
      (5, None, 11);
    ]

(* --- service --- *)

let bounds_s = function
  | None -> "None"
  | Some (b : ML.bounds) ->
      Printf.sprintf "counts=%s total=%s" (counts_s (Some b.counts))
        (match b.total_bytes with
         | None -> "None"
         | Some w -> Printf.sprintf "%d/%d" w.trigger w.target)

let sent i p v a : ML.counts = { image = i; pdf = p; video = v; audio = a }

let () =
  let svc = ML.make_service () in
  let route = ML.route_key ~provider_id:"prov" ~model_id:"m1" ~base_url:None in
  let route2 =
    ML.route_key ~provider_id:"prov" ~model_id:"m1"
      ~base_url:(Some "https://x")
  in
  Printf.printf "route %s | %s\n" (hex route) (hex route2);
  Printf.printf "svc0 bounds %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route));
  (* explicit shared across route *)
  Printf.printf "svc1 record %b\n"
    (ML.record_count_failure svc ~session_id:"s1" ~route
       ~message:"max 3 images" ~sent:(sent 10 0 0 0));
  Printf.printf "svc1 s1 %s\n" (bounds_s (ML.bounds svc ~session_id:"s1" ~route));
  Printf.printf "svc1 s2 %s\n" (bounds_s (ML.bounds svc ~session_id:"s2" ~route));
  Printf.printf "svc1 other-route %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:route2));
  (* Reuse: prev 3 < sent 10, max 5 >= 3 -> true, no write *)
  Printf.printf "svc2 reuse %b\n"
    (ML.record_count_failure svc ~session_id:"s1" ~route
       ~message:"max 5 images" ~sent:(sent 10 0 0 0));
  Printf.printf "svc2 s1 %s\n" (bounds_s (ML.bounds svc ~session_id:"s1" ~route));
  (* scoped per turn: session only *)
  Printf.printf "svc3 scoped %b\n"
    (ML.record_count_failure svc ~session_id:"s3" ~route:route2
       ~message:"max 3 images per turn" ~sent:(sent 10 0 0 0));
  Printf.printf "svc3 s3 %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s3" ~route:route2));
  Printf.printf "svc3 s4 %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s4" ~route:route2));
  (* scoped variants: per turns / per  turn / PER TURN *)
  List.iter
    (fun (label, message) ->
      let svc = ML.make_service () in
      let r = "r" in
      let ok =
        ML.record_count_failure svc ~session_id:"a" ~route:r ~message
          ~sent:(sent 10 0 0 0)
      in
      Printf.printf "scoped %s ok=%b other-session=%s\n" label ok
        (bounds_s (ML.bounds svc ~session_id:"b" ~route:r)))
    [
      ("per-turn", "max 3 images per turn");
      ("per-message", "max 3 images per message");
      ("per-turns", "max 3 images per turns");
      ("per-2space", "max 3 images per  turn");
      ("PER-TURN", "MAX 3 IMAGES PER TURN");
      ("per-turn-x", "max 3 images per turnx");
    ];
  (* halved: no max, session only *)
  let svc = ML.make_service () in
  Printf.printf "svc4 halved %b\n"
    (ML.record_count_failure svc ~session_id:"s1" ~route:"r"
       ~message:"too many images" ~sent:(sent 10 0 0 0));
  Printf.printf "svc4 s1 %s s2 %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"))
    (bounds_s (ML.bounds svc ~session_id:"s2" ~route:"r"));
  (* sent=0 skipped *)
  Printf.printf "svc5 sent0 %b\n"
    (ML.record_count_failure svc ~session_id:"s9" ~route:"r2"
       ~message:"max 3 images" ~sent:(sent 0 5 0 0));
  Printf.printf "svc5 bounds %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s9" ~route:"r2"));
  (* no kind: all kinds, explicit shared *)
  let svc = ML.make_service () in
  Printf.printf "svc6 allkinds %b\n"
    (ML.record_count_failure svc ~session_id:"s1" ~route:"r"
       ~message:"limit of 2" ~sent:(sent 4 4 0 1));
  Printf.printf "svc6 s2 %s\n" (bounds_s (ML.bounds svc ~session_id:"s2" ~route:"r"));
  (* payload failures *)
  let svc = ML.make_service () in
  List.iter
    (fun n ->
      Printf.printf "payload %d -> %b bounds %s\n" n
        (ML.record_payload_failure svc ~session_id:"s1" ~route:"r"
           ~sent_bytes:n)
        (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r")))
    [ 0; -5; 100; 50; 1000; 1; 1 ];
  (* counts preserved across payload patch and vice versa *)
  let svc = ML.make_service () in
  ignore
    (ML.record_count_failure svc ~session_id:"s1" ~route:"r"
       ~message:"too many images" ~sent:(sent 10 0 0 0));
  ignore (ML.record_payload_failure svc ~session_id:"s1" ~route:"r" ~sent_bytes:100);
  Printf.printf "svc7 counts+payload %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"));
  ignore
    (ML.record_count_failure svc ~session_id:"s1" ~route:"r"
       ~message:"too many pdfs" ~sent:(sent 0 8 0 0));
  Printf.printf "svc7 +pdf %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"));
  (* clear_session: session gone, route kept *)
  let svc = ML.make_service () in
  ignore
    (ML.record_count_failure svc ~session_id:"s1" ~route:"r"
       ~message:"max 3 images" ~sent:(sent 10 0 0 0));
  ignore (ML.record_payload_failure svc ~session_id:"s1" ~route:"r" ~sent_bytes:100);
  ML.clear_session svc "s1";
  Printf.printf "svc8 cleared s1 %s s2 %s\n"
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"))
    (bounds_s (ML.bounds svc ~session_id:"s2" ~route:"r"));
  (* no shrink: max >= sent and prev max_int, count small *)
  let svc = ML.make_service () in
  Printf.printf "svc9 noshrink %b bounds %s\n"
    (ML.record_count_failure svc ~session_id:"s1" ~route:"r"
       ~message:"max 10 images" ~sent:(sent 10 0 0 0))
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"));
  Printf.printf "svc9 count1 %b bounds %s\n"
    (ML.record_count_failure svc ~session_id:"s1" ~route:"r"
       ~message:"too many images" ~sent:(sent 1 0 0 0))
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"))

(* --- wire --- *)

let base : Message.base = { id = "m1"; metadata = None; time_created = 0L }

let att fields = Message.Object fields

let str k v = (k, Message.String v)

let () =
  Printf.printf "wire route empty %s full %s\n"
    (hex (W.route ~provider_id:"p" ~model_id:"m" ~base_url:""))
    (hex (W.route ~provider_id:"p" ~model_id:"m" ~base_url:"https://x"));
  Printf.printf "wire recoveries %d\n" W.max_media_recoveries;
  List.iter
    (fun p -> Printf.printf "recoverable %s %b\n" (hex p) (W.recoverable p))
    [ "media-limit"; "payload-too-large"; "other"; "" ];
  List.iteri
    (fun i j ->
      Printf.printf "attach %d %s\n" i
        (match W.attachment_part j with
         | None -> "None"
         | Some part -> part_s part))
    [
      att [ str "mime" "image/png"; str "data" "AAAA"; str "name" "a.png" ];
      att [ str "mime" "image/png" ];
      att [ str "data" "AAAA" ];
      att [ ("mime", Message.Int 3); str "data" "AAAA" ];
      att [ str "mime" "image/png"; ("data", Message.Int 3) ];
      att [ str "mime" "image/png"; ("name", Message.Bool true) ];
      att [ str "mime" "image/png"; str "mime" "text/plain"; str "data" "AA" ];
      Message.String "x";
      Message.Array [];
      Message.Null;
      att [];
    ]

let hist_s (h : Message.t list) =
  String.concat " | "
    (List.map
       (function
         | Message.User u ->
             Printf.sprintf "U[%s|files=%s]" u.text
               (match u.files with
                | None -> "none"
                | Some fs -> string_of_int (List.length fs))
         | Message.Assistant a ->
             "A["
             ^ String.concat ","
                 (List.map
                    (function
                      | Message.Text t -> "text:" ^ t.text
                      | Message.Reasoning _ -> "reasoning"
                      | Message.Compaction_part _ -> "compaction"
                      | Message.Tool t ->
                          "tool:" ^ Message.tool_state_status t.state)
                    a.content)
             ^ "]"
         | Message.System s -> "Sys[" ^ s.text ^ "]"
         | Message.Synthetic s -> "Syn[" ^ s.text ^ "]"
         | Message.AgentSelected _ -> "AgentSel"
         | Message.ModelSelected _ -> "ModelSel"
         | Message.Idle _ -> "Idle"
         | Message.Compaction _ -> "Compaction"
         | Message.LocationSwitched l -> "Loc[" ^ l.location.directory ^ "]"
         | Message.Skill s -> "Skill[" ^ s.text ^ "]"
         | Message.Shell s ->
             Printf.sprintf "Shell[%s|%s]" s.command
               (match s.output with None -> "-" | Some o -> o.output))
       h)

let assistant content : Message.t =
  Message.Assistant
    {
      base;
      agent = "a";
      model = { id = "m"; providerID = "p"; variant = None };
      credentialID = None;
      content;
      snapshot = None;
      finish = None;
      rawFinish = None;
      native = None;
      cost = None;
      tokens = None;
      error = None;
      retry = None;
      time_first_token = None;
      time_streamed = None;
      time_completed = None;
    }

let tool state : Message.assistant_content =
  Message.Tool
    {
      id = "t1";
      name = "read";
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed = None;
    }

let err : Message.error =
  { type_ = "x"; message = "boom"; status = None; retryAfterMs = None }

let history_all : Message.t list =
  [
    Message.User
      {
        base;
        text = "look";
        files =
          Some
            [
              att [ str "mime" "image/png"; str "data" "AAAA";
                    str "name" "a.png" ];
              att [ str "data" "BBBB" ];
              att [ str "mime" "application/pdf" ];
            ];
        agents = None;
        skills = None;
      };
    Message.User
      { base; text = ""; files = Some []; agents = None; skills = None };
    Message.User
      { base; text = "plain"; files = None; agents = None; skills = None };
    Message.Synthetic { base; text = "syn"; description = None };
    Message.System { base; text = "sys"; description = Some "d" };
    assistant
      [
        Message.Text { text = "hi"; native = None };
        Message.Reasoning
          { text = "think"; native = None; time_created = None;
            time_completed = None };
        Message.Compaction_part
          { provider = "p"; id = None; encrypted = None; text = Some "c" };
        tool (Message.Streaming { input = "{}" });
        tool (Message.Running { input = []; metadata = []; data = None });
        tool
          (Message.Completed
             {
               input = [];
               content =
                 [
                   Message.ToolText { text = "out" };
                   Message.ToolFile
                     { uri = "data:image/png;base64,AAAA";
                       mime = "image/png"; name = Some "f.png" };
                 ];
               metadata = None;
             });
        tool
          (Message.Error
             {
               input = [];
               error = err;
               content =
                 Some [ Message.ToolText { text = "partial" } ];
               metadata = None;
             });
        tool
          (Message.Error
             { input = []; error = err; content = None; metadata = None });
      ];
    Message.Skill { base; skill = "sk"; name = "n"; text = "skilltext" };
    Message.Shell
      {
        base;
        shellID = "sh1";
        command = "ls";
        status = "completed";
        exit = Some 0.;
        output =
          Some { output = "file.txt"; cursor = 0; size = 8; truncated = false };
        time_completed = None;
      };
    Message.Shell
      {
        base;
        shellID = "sh2";
        command = "pwd";
        status = "running";
        exit = None;
        output = None;
        time_completed = None;
      };
    Message.LocationSwitched
      {
        base;
        location = { directory = "/tmp/x"; workspaceID = None };
        projectID = None;
        subpath = None;
        previous = None;
      };
    Message.AgentSelected { base; agent = "a2"; previous = None };
    Message.ModelSelected
      { base; model = { id = "m2"; providerID = "p"; variant = None };
        previous = None };
    Message.Idle { base; outcome = "done"; error = None };
    Message.Compaction
      {
        base;
        reason = "auto";
        status =
          Message.Compaction_completed
            {
              model = None;
              credentialID = None;
              native_messages = None;
              native_extra = [];
              summary = "sum";
              cost = None;
              tokens = None;
            };
      };
  ]

let () =
  Printf.printf "of_history %s\n" (msgs_s (W.of_history history_all));
  let counts, bytes = W.measure_history history_all in
  Printf.printf "measure_history i=%d p=%d v=%d a=%d bytes=%d\n" counts.image
    counts.pdf counts.video counts.audio bytes;
  List.iter
    (fun t ->
      Printf.printf "is_note %s %b\n" (hex t) (W.is_removed_note t))
    [ "[This image was removed]"; "[This "; "[This"; "[this x]"; " [This x]";
      ""; "[Thisx]" ];
  let bounded =
    [
      msg "user" [ ML.Text "[This one]"; ML.Text "ordinary";
                   ML.Media { mime = "image/png"; name = None;
                              source = ML.Remote } ];
      msg "assistant"
        [ ML.Tool_result
            [ ML.Tool_text "[This tool note]"; ML.Tool_text "plain" ] ];
      msg "user" [];
    ]
  in
  Printf.printf "removed_notes %s\n"
    (String.concat " | "
       (List.map (fun ns -> "[" ^ String.concat ";" ns ^ "]")
          (W.removed_notes bounded)))

let () =
  let notes = [ [ "n1"; "n2" ]; []; [ "n3" ]; [ "n4" ]; [ "n5" ]; [ "n6" ] ] in
  let h =
    [
      Message.User
        {
          base;
          text = "hello";
          files = Some [ att [ str "mime" "image/png"; str "data" "AA" ] ];
          agents = None;
          skills = None;
        };
      Message.User
        { base; text = "keep"; files = None; agents = None; skills = None };
      Message.User
        { base; text = ""; files = None; agents = None; skills = None };
      Message.Synthetic { base; text = ""; description = None };
      assistant [ Message.Text { text = "ans"; native = None } ];
      Message.System { base; text = "sys"; description = None };
    ]
  in
  Printf.printf "append_notes %s\n" (hist_s (W.append_notes h notes));
  (* map2 length mismatch *)
  (try
     ignore (W.append_notes h [ [ "x" ] ]);
     Printf.printf "append_mismatch no-raise\n"
   with Invalid_argument m ->
     Printf.printf "append_mismatch Invalid_argument %s\n" (hex m))

let () =
  (* bound_history / record_failure through the global service;
     unique session/route per scenario *)
  let big_user n : Message.t =
    Message.User
      {
        base;
        text = "pics";
        files =
          Some
            (List.init n (fun _ ->
                 att [ str "mime" "image/png"; str "data" (mib 10) ]));
        agents = None;
        skills = None;
      }
  in
  let h = [ big_user 3 ] in
  let bounded, (counts, bytes) =
    W.bound_history ~session_id:"wire-s1" ~route:"wire-r1" h
  in
  Printf.printf "bound_history default %s counts i=%d bytes=%d\n"
    (hist_s bounded) counts.image bytes;
  (* record explicit cap 1, then bound again: count cap trims to
     window target 1 *)
  Printf.printf "record_failure media %b\n"
    (W.record_failure ~session_id:"wire-s1" ~route:"wire-r1"
       ~problem:"media-limit" ~message:"max 1 images"
       ~sent:(sent 3 0 0 0, bytes));
  let bounded, (counts, bytes) =
    W.bound_history ~session_id:"wire-s1" ~route:"wire-r1" h
  in
  Printf.printf "bound_history capped %s counts i=%d bytes=%d\n"
    (hist_s bounded) counts.image bytes;
  Printf.printf "record_failure payload %b\n"
    (W.record_failure ~session_id:"wire-s2" ~route:"wire-r2"
       ~problem:"payload-too-large" ~message:"too big"
       ~sent:(sent 0 0 0 0, 100));
  Printf.printf "record_failure other %b\n"
    (W.record_failure ~session_id:"wire-s2" ~route:"wire-r2"
       ~problem:"rate-limit" ~message:"slow" ~sent:(sent 0 0 0 0, 100));
  W.clear_session "wire-s1";
  let bounded, (counts, _) =
    W.bound_history ~session_id:"wire-s1" ~route:"wire-r1" h
  in
  Printf.printf "bound_history after clear (route cap kept) %s counts i=%d\n"
    (hist_s bounded) counts.image

(* --- probe extras: caps biting, replace_media, negatives --- *)

let () =
  List.iter
    (fun msg ->
      let ks, mx = ML.parse_media_count_limit msg in
      Printf.printf "parseX [%s] max=%s msg=%s\n" (kinds_s ks) (opt_i mx)
        (hex msg))
    [ "max 3 images, max 5 pdfs"; "5 images > 3 pdfs";
      "error: too_many_images, max is 4"; "max 3 images max 5 images" ];
  List.iter
    (fun t ->
      let w = ML.to_window t in
      Printf.printf "windowX %d -> %d/%d\n" t w.trigger w.target)
    [ 6; 7; 8; 9 ];
  List.iter
    (fun (count, mx, prev) ->
      Printf.printf "nextX count=%d max=%s prev=%d -> %s\n" count (opt_i mx)
        prev
        (match ML.next_cap ~count ~max:mx ~prev with
         | None -> "None"
         | Some ML.Reuse -> "Reuse"
         | Some (ML.Explicit n) -> "Explicit " ^ string_of_int n
         | Some (ML.Halved n) -> "Halved " ^ string_of_int n))
    [ (-1, None, 5); (5, None, -1); (5, Some (-2), 3); (0, None, 0) ];
  (* replace_media direct: closure sees mime/name/size, system skipped *)
  let seen = ref [] in
  let replaced =
    ML.replace_media
      [ msg "system" [ img_mib 1 ];
        msg "user" [ media_part "image/png" 5; ML.Text "keep" ];
        msg "assistant"
          [ ML.Tool_result
              [ ML.Tool_file { uri = "data:x"; mime = "video/mp4";
                               name = Some "v" };
                ML.Tool_text "t" ] ] ]
      (fun ~mime ~name ~size ->
        seen := (mime, name, size) :: !seen;
        if mime = "image/png" then Some "REPLACED" else None)
  in
  Printf.printf "replace seen %s\n"
    (String.concat ";"
       (List.rev_map
          (fun (m, n, s) ->
            Printf.sprintf "%s/%s/%d" m
              (match n with None -> "-" | Some x -> x) s)
          !seen));
  Printf.printf "replace out %s\n" (msgs_s replaced);
  show_bound "b_av_exact" None
    [ msg "user"
        (List.init 4 (fun _ -> media_part "audio/mpeg" (15 * 1024 * 1024))) ];
  show_bound "b_ov_pdf" (Some { ML.counts = [ (ML.Pdf, win 1 1) ];
                                total_bytes = None })
    [ msg "user" [ media_part "application/pdf" 5;
                   media_part "application/pdf" 5 ] ];
  (* negative windows: oracle bound loop cuts past the sizes
     array and raises; learned windows are never negative *)
  (try
     ignore
       (ML.bound_media [ msg "user" [ media_part "image/png" 5 ] ]
          (Some { ML.counts = []; total_bytes = Some (win (-1) (-2)) }));
     Printf.printf "b_ov_neg_total no-raise\n"
   with Invalid_argument m ->
     Printf.printf "b_ov_neg_total Invalid_argument %s\n" (hex m));
  (try
     ignore
       (ML.bound_media [ msg "user" [ media_part "image/png" 5; img_remote ] ]
          (Some { ML.counts = [ (ML.Image, win (-1) (-1)) ];
                  total_bytes = None }));
     Printf.printf "b_ov_neg_count no-raise\n"
   with Invalid_argument m ->
     Printf.printf "b_ov_neg_count Invalid_argument %s\n" (hex m))

let () =
  let svc = ML.make_service () in
  let r1 =
    ML.record_count_failure svc ~session_id:"s1" ~route:"r"
      ~message:"max 5 images" ~sent:(sent 10 0 0 0)
  in
  Printf.printf "svcX r1 %b %s\n" r1
    (bounds_s (ML.bounds svc ~session_id:"s2" ~route:"r"));
  let r2 =
    ML.record_count_failure svc ~session_id:"s1" ~route:"r"
      ~message:"max 3 images" ~sent:(sent 10 0 0 0)
  in
  Printf.printf "svcX r2 explicit-tighter %b %s\n" r2
    (bounds_s (ML.bounds svc ~session_id:"s2" ~route:"r"));
  let r3 =
    ML.record_count_failure svc ~session_id:"s1" ~route:"r"
      ~message:"too many images" ~sent:(sent 10 0 0 0)
  in
  Printf.printf "svcX r3 reuse %b %s\n" r3
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"));
  (* session scoped cap merges over route cap *)
  let r4 =
    ML.record_count_failure svc ~session_id:"s1" ~route:"r"
      ~message:"max 2 images per turn" ~sent:(sent 10 0 0 0)
  in
  Printf.printf "svcX r4 scoped-tighter %b s1=%s s2=%s\n" r4
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"))
    (bounds_s (ML.bounds svc ~session_id:"s2" ~route:"r"));
  ML.clear_session svc "nobody";
  Printf.printf "svcX clear-unknown ok s1=%s\n"
    (bounds_s (ML.bounds svc ~session_id:"s1" ~route:"r"))

let () =
  (* wire: learned count cap bites on small images; payload cap
     bites via total_bytes *)
  let small_user n : Message.t =
    Message.User
      {
        base;
        text = "pics";
        files =
          Some
            (List.init n (fun _ ->
                 att [ str "mime" "image/png"; str "data" "AAAA" ]));
        agents = None;
        skills = None;
      }
  in
  let h = [ small_user 3 ] in
  let ok =
    W.record_failure ~session_id:"wire2-s1" ~route:"wire2-r1"
      ~problem:"media-limit" ~message:"max 1 images"
      ~sent:(sent 3 0 0 0, 12)
  in
  let bounded, (counts, bytes) =
    W.bound_history ~session_id:"wire2-s1" ~route:"wire2-r1" h
  in
  Printf.printf "wireX cap ok=%b %s counts i=%d bytes=%d\n" ok
    (hist_s bounded) counts.image bytes;
  let ok =
    W.record_failure ~session_id:"wire2-s2" ~route:"wire2-r2"
      ~problem:"payload-too-large" ~message:"big"
      ~sent:(sent 3 0 0 0, 9)
  in
  let bounded, (counts, bytes) =
    W.bound_history ~session_id:"wire2-s2" ~route:"wire2-r2" h
  in
  Printf.printf "wireX payload ok=%b %s counts i=%d bytes=%d\n" ok
    (hist_s bounded) counts.image bytes
