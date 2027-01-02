#!/usr/bin/env python3
# Generate diff18/oracle_media.inc + diff18/rattle_media.inc
# from one shared case table so both sides run the same cases
# in the same order. Scenario bodies are hand-written per
# language below and mirror each other line for line.
import pathlib

here = pathlib.Path(__file__).resolve().parent

parse_cases = [
    "max 3 images", "maximum 3 images", "MAX 3 IMAGES", "max:3",
    "max: 3 images", "max (3 images", "max(3", "max allowed 3",
    "max allowed images 3", "max allowed number of images is 3",
    "max number of images 3", "max images 3", "max images: 3",
    "max images for model gpt-4o is 3", "max for model x 3",
    "max of 3", "max is 3", "max of images 3", "max is images 3",
    "maximal 3", "xmax 3 images", "_max 3 images", "max3 images",
    "max 3images", "max 0 images", "max 0007 images",
    "max 99999999999999999999999 images",
    "max 4611686018427387903 images",
    "max 4611686018427387904 images", "max 3.5 images",
    "max\t\n 3 images", "max\x0b3 images", "max one image",
    "maximum allowed number of documents: 2",
    "at most 3 images", "at most 3 new images", "at most 3 image(s)",
    "at most 3 imagesx", "at most 3  images", "AT MOST 3 IMAGES",
    "at most one image", "at most 3 pdf", "at most 3 document",
    "at most 3 audios",
    "images > 3", "10 > 3", "pages > 3", "page>3", "image>3",
    "3>2 images", "a > 3", "images >> 3", "10 images > 5",
    "images > 03", "videos>2",
    "limit of 3", "limit (3", "limit(3", "limit 3", "limits of 3",
    "limit of of 3", "limit of 3 images",
    "may include one image", "may include One image",
    "may include 2 images", "may include one images",
    "may include 12 documents", "may include 1 image per message",
    "one image",
    "limit of 9, max 3 images", "at most 8 images, max 3",
    "may include 2 images; at most 5 images",
    "images > 9, limit of 4",
    "images and pdfs", "pdfs and images", "too_many_images",
    "too_many_pdfs too_many_videos too_many_audios",
    "too many images", "documentation", "documents", "image",
    "hello", "", "max", "audio video pdf image",
    "max 3 images per turn", "max 3 images per turns",
    "max 3 images, max 5 pdfs", "5 images > 3 pdfs",
    "error: too_many_images, max is 4", "max 3 images max 5 images",
]

essence_cases = [
    "Image/PNG; charset=x", " text/html ; a=b", "\timage/png\r\n",
    "\x0bimage/png", "image/png\x0c", "", ";", " ; ", "IMAGE/PDF",
    "application/pdf;name=x", "image /png", "image/png; ", "  ",
    "\xc3\x84BC/x",
]

kind_cases = [
    "image/png;x", "IMAGE/PNG", "application/pdf",
    "application/pdfx", "application/pdf;x", "image", "image/",
    "audio/mpeg", "video/mp4", "text/plain", "", " image/png ",
]

note_cases = [  # (mime, name or None)
    ("image/png", "a.png"), ("image/png", None),
    ("application/pdf", "doc.pdf"), ("application/pdf", None),
    ("video/mp4", ""), ("audio/mpeg", None),
    ("text/plain", "x.txt"), ("text/plain", None),
    ("IMAGE/PNG; x=1", None),
]

bytes_cases = [0, 1, 2, 3, 4, 5, 6, 7, 100]

window_cases = [-5, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 100, 101,
                4611686018427387903, 4611686018427387902]

# (count, max or None, prev); prev = MAX means max_int
MAX = 4611686018427387903
next_cases = [
    (10, 3, MAX), (10, 5, 3), (10, 3, 3), (10, 10, MAX),
    (10, None, MAX), (10, None, 4), (10, None, 20), (10, None, 21),
    (1, None, MAX), (1, 0, 5), (1, 0, 0), (0, 0, 5),
    (2, None, MAX), (3, None, MAX), (10, 0, MAX), (10, 12, 8),
    (10, 8, 12), (5, 5, 5), (5, None, 5), (5, None, 4),
    (5, None, 10), (5, None, 11),
    (-1, None, 5), (5, None, -1), (5, -2, 3), (0, None, 0),
]

is_note_cases = [
    "[This image was removed]", "[This ", "[This", "[this x]",
    " [This x]", "", "[Thisx]",
]

recoverable_cases = ["media-limit", "payload-too-large", "other", ""]


def ml_str(s):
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


def rt_str(s):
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


def ml_list(items):
    return "[ " + "; ".join(items) + " ]"


def rt_list(items):
    return "vec![" + ", ".join(items) + "]"


oracle_tables = f"""
  let med_parse_cases = {ml_list([ml_str(s) for s in parse_cases])} in
  let med_essence_cases = {ml_list([ml_str(s) for s in essence_cases])} in
  let med_kind_cases = {ml_list([ml_str(s) for s in kind_cases])} in
  let med_note_cases =
    {ml_list(['(%s, %s)' % (ml_str(m), 'None' if n is None else 'Some ' + ml_str(n)) for m, n in note_cases])}
  in
  let med_bytes_cases = {ml_list([str(n) for n in bytes_cases])} in
  let med_window_cases = {ml_list([str(n) for n in window_cases])} in
  let med_next_cases =
    {ml_list(['(%d, %s, %d)' % (c, 'None' if m is None else 'Some (%d)' % m, p) for c, m, p in next_cases])}
  in
  let med_is_note_cases = {ml_list([ml_str(s) for s in is_note_cases])} in
  let med_recoverable_cases =
    {ml_list([ml_str(s) for s in recoverable_cases])}
  in
"""

rattle_tables = f"""
    let med_parse_cases: Vec<&[u8]> =
        {rt_list([rt_str(s) for s in parse_cases])};
    let med_essence_cases: Vec<&[u8]> =
        {rt_list([rt_str(s) for s in essence_cases])};
    let med_kind_cases: Vec<&[u8]> =
        {rt_list([rt_str(s) for s in kind_cases])};
    let med_note_cases: Vec<(&[u8], Option<&[u8]>)> =
        {rt_list(['(%s, %s)' % (rt_str(m), 'None' if n is None else 'Some(%s.as_slice())' % rt_str(n)) for m, n in note_cases])};
    let med_bytes_cases: Vec<usize> =
        {rt_list([str(n) for n in bytes_cases])};
    let med_window_cases: Vec<i64> =
        {rt_list([str(n) for n in window_cases])};
    let med_next_cases: Vec<(i64, Option<i64>, i64)> =
        {rt_list(['(%d, %s, %d)' % (c, 'None' if m is None else 'Some(%d)' % m, p) for c, m, p in next_cases])};
    let med_is_note_cases: Vec<&[u8]> =
        {rt_list([rt_str(s) for s in is_note_cases])};
    let med_recoverable_cases: Vec<&[u8]> =
        {rt_list([rt_str(s) for s in recoverable_cases])};
"""

oracle_body = r'''
  let med_kinds_s ks = String.concat "," (List.map ML.kind_name ks) in
  let med_opt_i = function None -> "None" | Some n -> string_of_int n in
  List.iteri
    (fun i msg ->
      let ks, mx = ML.parse_media_count_limit msg in
      p
        (Printf.sprintf "med_parse_%d" i)
        (Printf.sprintf "[%s] max=%s" (med_kinds_s ks) (med_opt_i mx)))
    med_parse_cases;
  List.iteri
    (fun i m ->
      p (Printf.sprintf "med_essence_%d" i) (Mime.essence m))
    med_essence_cases;
  List.iteri
    (fun i m ->
      p
        (Printf.sprintf "med_kind_%d" i)
        (Printf.sprintf "media=%s modality=%s"
           (match ML.media_kind m with
            | None -> "None"
            | Some k -> ML.kind_name k)
           (match ML.mime_to_modality m with
            | None -> "None"
            | Some k -> ML.kind_name k)))
    med_kind_cases;
  List.iteri
    (fun i (mime, name) ->
      p (Printf.sprintf "med_note_%d" i) (ML.removed_note ~mime ~name))
    med_note_cases;
  List.iter
    (fun n ->
      p
        (Printf.sprintf "med_bytes_%d" n)
        (Printf.sprintf "base64=%d bytes=%d remote=%d"
           (ML.media_bytes (ML.Base64 (String.make n 'a')))
           (ML.media_bytes (ML.Bytes (String.make n 'a')))
           (ML.media_bytes ML.Remote)))
    med_bytes_cases;
  (* measure / bound scenarios; big payloads are String.make
     lengths (media_bytes only reads lengths) *)
  let med_mib n = String.make (n * 1024 * 1024) 'a' in
  let med_img_mib n : ML.part =
    ML.Media { mime = "image/png"; name = None; source = ML.Base64 (med_mib n) }
  in
  let med_img_remote : ML.part =
    ML.Media { mime = "image/png"; name = Some "r.png"; source = ML.Remote }
  in
  let med_media_part mime size : ML.part =
    ML.Media { mime; name = None; source = ML.Base64 (String.make size 'a') }
  in
  let med_msg role content : ML.message = { role; content } in
  let med_esc s =
    let b = Buffer.create (String.length s) in
    String.iter
      (fun c ->
        match c with
        | '\\' -> Buffer.add_string b "\\\\"
        | '\n' -> Buffer.add_string b "\\n"
        | '\r' -> Buffer.add_string b "\\r"
        | c -> Buffer.add_char b c)
      s;
    Buffer.contents b
  in
  let med_part_s = function
    | ML.Text t -> "T:" ^ med_esc t
    | ML.Media { mime; name; source } ->
        Printf.sprintf "M:%s:%d:%s" mime (ML.media_bytes source)
          (match name with None -> "-" | Some n -> n)
    | ML.Tool_result items ->
        "R["
        ^ String.concat ","
            (List.map
               (function
                 | ML.Tool_text t -> "t:" ^ med_esc t
                 | ML.Tool_file { uri; mime; name } ->
                     Printf.sprintf "f:%s:%s:%s" mime
                       (if String.length uri < 60 then uri
                        else "len" ^ string_of_int (String.length uri))
                       (match name with None -> "-" | Some n -> n))
               items)
        ^ "]"
  in
  let med_msgs_s ms =
    String.concat " | "
      (List.map
         (fun (m : ML.message) ->
           m.role ^ "[" ^ String.concat "," (List.map med_part_s m.content)
           ^ "]")
         ms)
  in
  let med_win trigger target : ML.window = { trigger; target } in
  let med_show_bound label overrides ms =
    let counts, bytes = ML.measure_media ms in
    p
      ("med_bound_" ^ label ^ "_measure")
      (Printf.sprintf "i=%d p=%d v=%d a=%d bytes=%d" counts.image counts.pdf
         counts.video counts.audio bytes);
    p ("med_bound_" ^ label) (med_msgs_s (ML.bound_media ms overrides))
  in
  med_show_bound "empty" None [];
  med_show_bound "img_25" None [ med_msg "user" [ med_img_mib 25 ] ];
  med_show_bound "img_26" None [ med_msg "user" [ med_img_mib 26 ] ];
  med_show_bound "img_10x3" None
    [ med_msg "user" [ med_img_mib 10; med_img_mib 10; med_img_mib 10 ] ];
  med_show_bound "img_15_10" None
    [ med_msg "user" [ med_img_mib 15; med_img_mib 10 ] ];
  med_show_bound "img_15_11" None
    [ med_msg "user" [ med_img_mib 15; med_img_mib 11 ] ];
  med_show_bound "remote_prefix" None
    [ med_msg "user"
        [ med_img_remote; med_img_mib 10; med_img_mib 10; med_img_mib 10 ] ];
  med_show_bound "system_user" None
    [ med_msg "system" [ med_img_mib 20 ]; med_msg "user" [ med_img_mib 20 ] ];
  med_show_bound "user_system_user" None
    [ med_msg "user" [ med_img_mib 10 ];
      med_msg "system" [ med_img_mib 20 ];
      med_msg "user" [ med_img_mib 10 ] ];
  med_show_bound "audio5" None
    [ med_msg "user" (List.init 5 (fun _ -> med_media_part "audio/mpeg" 10)) ];
  med_show_bound "video3x25" None
    [ med_msg "user"
        [ med_media_part "video/mp4" (25 * 1024 * 1024);
          med_media_part "video/mp4" (25 * 1024 * 1024);
          med_media_part "video/mp4" (25 * 1024 * 1024) ] ];
  med_show_bound "av_mix" None
    [ med_msg "user"
        (List.init 3 (fun _ -> med_media_part "audio/mpeg" 10)
        @ List.init 3 (fun _ -> med_media_part "video/mp4" 10)) ];
  med_show_bound "av_exact" None
    [ med_msg "user"
        (List.init 4 (fun _ -> med_media_part "audio/mpeg" (15 * 1024 * 1024)))
    ];
  med_show_bound "pdf30" None
    [ med_msg "user" [ med_media_part "application/pdf" (30 * 1024 * 1024) ] ];
  med_show_bound "unknown" None
    [ med_msg "user"
        [ med_media_part "text/plain" (30 * 1024 * 1024); med_img_mib 1 ] ];
  med_show_bound "toolfile" None
    [ med_msg "assistant"
        [ ML.Tool_result
            [ ML.Tool_text "hi";
              ML.Tool_file
                { uri = "data:image/png;base64," ^ med_mib 20;
                  mime = "image/png"; name = Some "t.png" };
              ML.Tool_file
                { uri = "https://x/y.png"; mime = "image/png"; name = None } ]
        ];
      med_msg "user" [ med_img_mib 10 ] ];
  med_show_bound "ov_count"
    (Some { ML.counts = [ (ML.Image, med_win 2 1) ]; total_bytes = None })
    [ med_msg "user"
        [ med_media_part "image/png" 5; med_media_part "image/png" 5;
          med_media_part "image/png" 5 ] ];
  med_show_bound "ov_count0"
    (Some { ML.counts = [ (ML.Image, med_win 0 0) ]; total_bytes = None })
    [ med_msg "user" [ med_img_remote; med_media_part "image/png" 5 ] ];
  med_show_bound "ov_total"
    (Some { ML.counts = []; total_bytes = Some (med_win 10 5) })
    [ med_msg "user"
        [ med_media_part "image/png" 4;
          med_media_part "application/pdf" 4;
          med_media_part "text/plain" 100;
          med_media_part "audio/mpeg" 4 ] ];
  med_show_bound "ov_dup"
    (Some
       { ML.counts = [ (ML.Image, med_win 1 1); (ML.Image, med_win 0 0) ];
         total_bytes = None })
    [ med_msg "user"
        [ med_media_part "image/png" 5; med_media_part "image/png" 5 ] ];
  med_show_bound "ov_remote_total"
    (Some { ML.counts = []; total_bytes = Some (med_win 10 5) })
    [ med_msg "user"
        [ med_img_remote; med_media_part "image/png" 8;
          med_media_part "image/png" 8 ] ];
  med_show_bound "ov_pdf"
    (Some { ML.counts = [ (ML.Pdf, med_win 1 1) ]; total_bytes = None })
    [ med_msg "user"
        [ med_media_part "application/pdf" 5;
          med_media_part "application/pdf" 5 ] ];
  med_show_bound "measure_roles" None
    [ med_msg "system" [ med_img_mib 1 ];
      med_msg "assistant"
        [ ML.Tool_result
            [ ML.Tool_file
                { uri = "data:application/pdf;base64,AAAA";
                  mime = "application/pdf"; name = None };
              ML.Tool_file
                { uri = "file:///x.pdf"; mime = "application/pdf";
                  name = None };
              ML.Tool_file
                { uri = "datax"; mime = "video/mp4"; name = None };
              ML.Tool_text "t" ] ];
      med_msg "user" [ ML.Text "x"; med_media_part "audio/mpeg" 7 ] ];
  (* replace_media direct *)
  let med_seen = ref [] in
  let med_replaced =
    ML.replace_media
      [ med_msg "system" [ med_img_mib 1 ];
        med_msg "user" [ med_media_part "image/png" 5; ML.Text "keep" ];
        med_msg "assistant"
          [ ML.Tool_result
              [ ML.Tool_file
                  { uri = "data:x"; mime = "video/mp4"; name = Some "v" };
                ML.Tool_text "t" ] ] ]
      (fun ~mime ~name ~size ->
        med_seen := (mime, name, size) :: !med_seen;
        if mime = "image/png" then Some "REPLACED" else None)
  in
  p "med_replace_seen"
    (String.concat ";"
       (List.rev_map
          (fun (m, n, s) ->
            Printf.sprintf "%s/%s/%d" m
              (match n with None -> "-" | Some x -> x)
              s)
          !med_seen));
  p "med_replace_out" (med_msgs_s med_replaced);
  (* to_window / merge_counts / next_cap *)
  List.iteri
    (fun i t ->
      let w = ML.to_window t in
      p
        (Printf.sprintf "med_window_%d" i)
        (Printf.sprintf "%d -> %d/%d" t w.trigger w.target))
    med_window_cases;
  let med_counts_s = function
    | None -> "None"
    | Some cs ->
        "["
        ^ String.concat ","
            (List.map
               (fun (k, (w : ML.window)) ->
                 Printf.sprintf "%s:%d/%d" (ML.kind_name k) w.trigger w.target)
               cs)
        ^ "]"
  in
  let med_img_w t = (ML.Image, med_win t t) in
  let med_pdf_w t = (ML.Pdf, med_win t t) in
  List.iteri
    (fun i (r, s) ->
      p
        (Printf.sprintf "med_merge_%d" i)
        (Printf.sprintf "%s + %s = %s" (med_counts_s r) (med_counts_s s)
           (med_counts_s (ML.merge_counts r s))))
    [ (None, None);
      (None, Some [ med_img_w 3 ]);
      (Some [ med_img_w 3 ], None);
      (Some [ med_img_w 5 ], Some [ med_img_w 3 ]);
      (Some [ med_img_w 3 ], Some [ med_img_w 5 ]);
      (Some [ med_img_w 3 ], Some [ med_img_w 3 ]);
      (Some [ med_img_w 5; med_pdf_w 9 ], Some [ med_pdf_w 4; med_img_w 6 ]);
      (Some [], Some [ med_img_w 3 ]);
      (Some [ med_img_w 3 ], Some []) ];
  List.iteri
    (fun i (count, mx, prev) ->
      p
        (Printf.sprintf "med_next_%d" i)
        (Printf.sprintf "count=%d max=%s prev=%d -> %s" count (med_opt_i mx)
           prev
           (match ML.next_cap ~count ~max:mx ~prev with
            | None -> "None"
            | Some ML.Reuse -> "Reuse"
            | Some (ML.Explicit n) -> "Explicit " ^ string_of_int n
            | Some (ML.Halved n) -> "Halved " ^ string_of_int n)))
    med_next_cases;
  (* service *)
  let med_bounds_s = function
    | None -> "None"
    | Some (b : ML.bounds) ->
        Printf.sprintf "counts=%s total=%s" (med_counts_s (Some b.counts))
          (match b.total_bytes with
           | None -> "None"
           | Some w -> Printf.sprintf "%d/%d" w.trigger w.target)
  in
  let med_sent i p_ v a : ML.counts =
    { image = i; pdf = p_; video = v; audio = a }
  in
  let med_svc = ML.make_service () in
  let med_route =
    ML.route_key ~provider_id:"prov" ~model_id:"m1" ~base_url:None
  in
  let med_route2 =
    ML.route_key ~provider_id:"prov" ~model_id:"m1"
      ~base_url:(Some "https://x")
  in
  p "med_route" (med_route ^ " | " ^ med_route2);
  p "med_svc0_bounds"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:med_route));
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:med_route
      ~message:"max 3 images" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svc1_record" (string_of_bool med_r);
  p "med_svc1_s1"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:med_route));
  p "med_svc1_s2"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s2" ~route:med_route));
  p "med_svc1_other_route"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:med_route2));
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:med_route
      ~message:"max 5 images" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svc2_reuse" (string_of_bool med_r);
  p "med_svc2_s1"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:med_route));
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s3" ~route:med_route2
      ~message:"max 3 images per turn" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svc3_scoped" (string_of_bool med_r);
  p "med_svc3_s3"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s3" ~route:med_route2));
  p "med_svc3_s4"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s4" ~route:med_route2));
  List.iter
    (fun (label, message) ->
      let svc = ML.make_service () in
      let ok =
        ML.record_count_failure svc ~session_id:"a" ~route:"r" ~message
          ~sent:(med_sent 10 0 0 0)
      in
      p
        ("med_scoped_" ^ label)
        (Printf.sprintf "ok=%b other-session=%s" ok
           (med_bounds_s (ML.bounds svc ~session_id:"b" ~route:"r"))))
    [ ("per_turn", "max 3 images per turn");
      ("per_message", "max 3 images per message");
      ("per_turns", "max 3 images per turns");
      ("per_2space", "max 3 images per  turn");
      ("PER_TURN", "MAX 3 IMAGES PER TURN");
      ("per_turn_x", "max 3 images per turnx") ];
  let med_svc = ML.make_service () in
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"too many images" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svc4_halved" (string_of_bool med_r);
  p "med_svc4_bounds"
    (Printf.sprintf "s1 %s s2 %s"
       (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"))
       (med_bounds_s (ML.bounds med_svc ~session_id:"s2" ~route:"r")));
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s9" ~route:"r2"
      ~message:"max 3 images" ~sent:(med_sent 0 5 0 0)
  in
  p "med_svc5_sent0" (string_of_bool med_r);
  p "med_svc5_bounds"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s9" ~route:"r2"));
  let med_svc = ML.make_service () in
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"limit of 2" ~sent:(med_sent 4 4 0 1)
  in
  p "med_svc6_allkinds" (string_of_bool med_r);
  p "med_svc6_s2"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s2" ~route:"r"));
  let med_svc = ML.make_service () in
  List.iteri
    (fun i n ->
      let ok =
        ML.record_payload_failure med_svc ~session_id:"s1" ~route:"r"
          ~sent_bytes:n
      in
      p
        (Printf.sprintf "med_payload_%d" i)
        (Printf.sprintf "%d -> %b bounds %s" n ok
           (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"))))
    [ 0; -5; 100; 50; 1000; 1; 1 ];
  let med_svc = ML.make_service () in
  ignore
    (ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
       ~message:"too many images" ~sent:(med_sent 10 0 0 0));
  ignore
    (ML.record_payload_failure med_svc ~session_id:"s1" ~route:"r"
       ~sent_bytes:100);
  p "med_svc7_counts_payload"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"));
  ignore
    (ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
       ~message:"too many pdfs" ~sent:(med_sent 0 8 0 0));
  p "med_svc7_pdf"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"));
  let med_svc = ML.make_service () in
  ignore
    (ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
       ~message:"max 3 images" ~sent:(med_sent 10 0 0 0));
  ignore
    (ML.record_payload_failure med_svc ~session_id:"s1" ~route:"r"
       ~sent_bytes:100);
  ML.clear_session med_svc "s1";
  p "med_svc8_cleared"
    (Printf.sprintf "s1 %s s2 %s"
       (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"))
       (med_bounds_s (ML.bounds med_svc ~session_id:"s2" ~route:"r")));
  let med_svc = ML.make_service () in
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"max 10 images" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svc9_halved_from_max" (string_of_bool med_r);
  p "med_svc9_bounds"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"));
  let med_r =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"too many images" ~sent:(med_sent 1 0 0 0)
  in
  p "med_svc9_count1" (string_of_bool med_r);
  p "med_svc9_bounds2"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"));
  let med_svc = ML.make_service () in
  let med_r1 =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"max 5 images" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svcX_r1"
    (Printf.sprintf "%b %s" med_r1
       (med_bounds_s (ML.bounds med_svc ~session_id:"s2" ~route:"r")));
  let med_r2 =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"max 3 images" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svcX_r2"
    (Printf.sprintf "%b %s" med_r2
       (med_bounds_s (ML.bounds med_svc ~session_id:"s2" ~route:"r")));
  let med_r3 =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"too many images" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svcX_r3"
    (Printf.sprintf "%b %s" med_r3
       (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r")));
  let med_r4 =
    ML.record_count_failure med_svc ~session_id:"s1" ~route:"r"
      ~message:"max 2 images per turn" ~sent:(med_sent 10 0 0 0)
  in
  p "med_svcX_r4"
    (Printf.sprintf "%b s1=%s s2=%s" med_r4
       (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"))
       (med_bounds_s (ML.bounds med_svc ~session_id:"s2" ~route:"r")));
  ML.clear_session med_svc "nobody";
  p "med_svcX_clear_unknown"
    (med_bounds_s (ML.bounds med_svc ~session_id:"s1" ~route:"r"));
  (* wire *)
  let med_base : Message.base =
    { id = "m1"; metadata = None; time_created = 0L }
  in
  let med_att fields = Message.Object fields in
  let med_str k v = (k, Message.String v) in
  p "med_wire_route"
    (W.route ~provider_id:"p" ~model_id:"m" ~base_url:""
    ^ " | "
    ^ W.route ~provider_id:"p" ~model_id:"m" ~base_url:"https://x");
  p "med_wire_recoveries" (string_of_int W.max_media_recoveries);
  List.iteri
    (fun i problem ->
      p
        (Printf.sprintf "med_recoverable_%d" i)
        (string_of_bool (W.recoverable problem)))
    med_recoverable_cases;
  List.iteri
    (fun i j ->
      p
        (Printf.sprintf "med_attach_%d" i)
        (match W.attachment_part j with
         | None -> "None"
         | Some part -> med_part_s part))
    [ med_att
        [ med_str "mime" "image/png"; med_str "data" "AAAA";
          med_str "name" "a.png" ];
      med_att [ med_str "mime" "image/png" ];
      med_att [ med_str "data" "AAAA" ];
      med_att [ ("mime", Message.Int 3); med_str "data" "AAAA" ];
      med_att [ med_str "mime" "image/png"; ("data", Message.Int 3) ];
      med_att [ med_str "mime" "image/png"; ("name", Message.Bool true) ];
      med_att
        [ med_str "mime" "image/png"; med_str "mime" "text/plain";
          med_str "data" "AA" ];
      Message.String "x";
      Message.Array [];
      Message.Null;
      med_att [] ];
  let med_hist_s (h : Message.t list) =
    String.concat " | "
      (List.map
         (function
           | Message.User u ->
               Printf.sprintf "U[%s|files=%s]" (med_esc u.text)
                 (match u.files with
                  | None -> "none"
                  | Some fs -> string_of_int (List.length fs))
           | Message.Assistant a ->
               "A["
               ^ String.concat ","
                   (List.map
                      (function
                        | Message.Text t -> "text:" ^ med_esc t.text
                        | Message.Reasoning _ -> "reasoning"
                        | Message.Compaction_part _ -> "compaction"
                        | Message.Tool t ->
                            "tool:" ^ Message.tool_state_status t.state)
                      a.content)
               ^ "]"
           | Message.System s -> "Sys[" ^ med_esc s.text ^ "]"
           | Message.Synthetic s -> "Syn[" ^ med_esc s.text ^ "]"
           | Message.AgentSelected _ -> "AgentSel"
           | Message.ModelSelected _ -> "ModelSel"
           | Message.Idle _ -> "Idle"
           | Message.Compaction _ -> "Compaction"
           | Message.LocationSwitched l ->
               "Loc[" ^ med_esc l.location.directory ^ "]"
           | Message.Skill s -> "Skill[" ^ med_esc s.text ^ "]"
           | Message.Shell s ->
               Printf.sprintf "Shell[%s|%s]" (med_esc s.command)
                 (match s.output with
                  | None -> "-"
                  | Some o -> med_esc o.output))
         h)
  in
  let med_assistant content : Message.t =
    Message.Assistant
      { base = med_base;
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
        time_completed = None }
  in
  let med_tool state : Message.assistant_content =
    Message.Tool
      { id = "t1";
        name = "read";
        executed = None;
        native = None;
        state;
        time_created = 0L;
        time_ran = None;
        time_completed = None }
  in
  let med_err : Message.error =
    { type_ = "x"; message = "boom"; status = None; retryAfterMs = None }
  in
  let med_history_all : Message.t list =
    [ Message.User
        { base = med_base;
          text = "look";
          files =
            Some
              [ med_att
                  [ med_str "mime" "image/png"; med_str "data" "AAAA";
                    med_str "name" "a.png" ];
                med_att [ med_str "data" "BBBB" ];
                med_att [ med_str "mime" "application/pdf" ] ];
          agents = None;
          skills = None };
      Message.User
        { base = med_base; text = ""; files = Some []; agents = None;
          skills = None };
      Message.User
        { base = med_base; text = "plain"; files = None; agents = None;
          skills = None };
      Message.Synthetic { base = med_base; text = "syn"; description = None };
      Message.System
        { base = med_base; text = "sys"; description = Some "d" };
      med_assistant
        [ Message.Text { text = "hi"; native = None };
          Message.Reasoning
            { text = "think"; native = None; time_created = None;
              time_completed = None };
          Message.Compaction_part
            { provider = "p"; id = None; encrypted = None; text = Some "c" };
          med_tool (Message.Streaming { input = "{}" });
          med_tool (Message.Running { input = []; metadata = []; data = None });
          med_tool
            (Message.Completed
               { input = [];
                 content =
                   [ Message.ToolText { text = "out" };
                     Message.ToolFile
                       { uri = "data:image/png;base64,AAAA";
                         mime = "image/png"; name = Some "f.png" } ];
                 metadata = None });
          med_tool
            (Message.Error
               { input = [];
                 error = med_err;
                 content = Some [ Message.ToolText { text = "partial" } ];
                 metadata = None });
          med_tool
            (Message.Error
               { input = []; error = med_err; content = None;
                 metadata = None }) ];
      Message.Skill
        { base = med_base; skill = "sk"; name = "n"; text = "skilltext" };
      Message.Shell
        { base = med_base;
          shellID = "sh1";
          command = "ls";
          status = "completed";
          exit = Some 0.;
          output =
            Some
              { output = "file.txt"; cursor = 0; size = 8; truncated = false };
          time_completed = None };
      Message.Shell
        { base = med_base;
          shellID = "sh2";
          command = "pwd";
          status = "running";
          exit = None;
          output = None;
          time_completed = None };
      Message.LocationSwitched
        { base = med_base;
          location = { directory = "/tmp/x"; workspaceID = None };
          projectID = None;
          subpath = None;
          previous = None };
      Message.AgentSelected { base = med_base; agent = "a2"; previous = None };
      Message.ModelSelected
        { base = med_base;
          model = { id = "m2"; providerID = "p"; variant = None };
          previous = None };
      Message.Idle { base = med_base; outcome = "done"; error = None };
      Message.Compaction
        { base = med_base;
          reason = "auto";
          status =
            Message.Compaction_completed
              { model = None;
                credentialID = None;
                native_messages = None;
                native_extra = [];
                summary = "sum";
                cost = None;
                tokens = None } } ]
  in
  p "med_of_history" (med_msgs_s (W.of_history med_history_all));
  let med_counts, med_bytes = W.measure_history med_history_all in
  p "med_measure_history"
    (Printf.sprintf "i=%d p=%d v=%d a=%d bytes=%d" med_counts.image
       med_counts.pdf med_counts.video med_counts.audio med_bytes);
  List.iteri
    (fun i t ->
      p
        (Printf.sprintf "med_is_note_%d" i)
        (string_of_bool (W.is_removed_note t)))
    med_is_note_cases;
  let med_bounded =
    [ med_msg "user"
        [ ML.Text "[This one]"; ML.Text "ordinary"; med_img_remote ];
      med_msg "assistant"
        [ ML.Tool_result
            [ ML.Tool_text "[This tool note]"; ML.Tool_text "plain" ] ];
      med_msg "user" [] ]
  in
  p "med_removed_notes"
    (String.concat " | "
       (List.map
          (fun ns -> "[" ^ String.concat ";" (List.map med_esc ns) ^ "]")
          (W.removed_notes med_bounded)));
  let med_notes =
    [ [ "n1"; "n2" ]; []; [ "n3" ]; [ "n4" ]; [ "n5" ]; [ "n6" ] ]
  in
  let med_h =
    [ Message.User
        { base = med_base;
          text = "hello";
          files =
            Some
              [ med_att [ med_str "mime" "image/png"; med_str "data" "AA" ] ];
          agents = None;
          skills = None };
      Message.User
        { base = med_base; text = "keep"; files = None; agents = None;
          skills = None };
      Message.User
        { base = med_base; text = ""; files = None; agents = None;
          skills = None };
      Message.Synthetic { base = med_base; text = ""; description = None };
      med_assistant [ Message.Text { text = "ans"; native = None } ];
      Message.System { base = med_base; text = "sys"; description = None } ]
  in
  p "med_append_notes" (med_hist_s (W.append_notes med_h med_notes));
  (try
     ignore (W.append_notes med_h [ [ "x" ] ]);
     p "med_append_mismatch" "no-raise"
   with Invalid_argument m -> p "med_append_mismatch" ("Invalid_argument " ^ m));
  (* bound_history / record_failure through the wire global
     service; unique session/route ids per scenario (the
     Rattle side passes a fresh caller-held service with the
     same ids, observably identical) *)
  let med_big_user n : Message.t =
    Message.User
      { base = med_base;
        text = "pics";
        files =
          Some
            (List.init n (fun _ ->
                 med_att
                   [ med_str "mime" "image/png";
                     med_str "data" (med_mib 10) ]));
        agents = None;
        skills = None }
  in
  let med_h = [ med_big_user 3 ] in
  let med_bounded, (med_counts, med_bytes) =
    W.bound_history ~session_id:"med-wire-s1" ~route:"med-wire-r1" med_h
  in
  p "med_bound_history_default"
    (Printf.sprintf "%s counts i=%d bytes=%d" (med_hist_s med_bounded)
       med_counts.image med_bytes);
  let med_ok =
    W.record_failure ~session_id:"med-wire-s1" ~route:"med-wire-r1"
      ~problem:"media-limit" ~message:"max 1 images"
      ~sent:(med_sent 3 0 0 0, med_bytes)
  in
  p "med_record_failure_media" (string_of_bool med_ok);
  let med_bounded, (med_counts, med_bytes) =
    W.bound_history ~session_id:"med-wire-s1" ~route:"med-wire-r1" med_h
  in
  p "med_bound_history_capped"
    (Printf.sprintf "%s counts i=%d bytes=%d" (med_hist_s med_bounded)
       med_counts.image med_bytes);
  let med_ok =
    W.record_failure ~session_id:"med-wire-s2" ~route:"med-wire-r2"
      ~problem:"payload-too-large" ~message:"too big"
      ~sent:(med_sent 0 0 0 0, 100)
  in
  p "med_record_failure_payload" (string_of_bool med_ok);
  let med_ok =
    W.record_failure ~session_id:"med-wire-s2" ~route:"med-wire-r2"
      ~problem:"rate-limit" ~message:"slow" ~sent:(med_sent 0 0 0 0, 100)
  in
  p "med_record_failure_other" (string_of_bool med_ok);
  W.clear_session "med-wire-s1";
  let med_bounded, (med_counts, _) =
    W.bound_history ~session_id:"med-wire-s1" ~route:"med-wire-r1" med_h
  in
  p "med_bound_history_cleared"
    (Printf.sprintf "%s counts i=%d" (med_hist_s med_bounded) med_counts.image);
  let med_small_user n : Message.t =
    Message.User
      { base = med_base;
        text = "pics";
        files =
          Some
            (List.init n (fun _ ->
                 med_att
                   [ med_str "mime" "image/png"; med_str "data" "AAAA" ]));
        agents = None;
        skills = None }
  in
  let med_h = [ med_small_user 3 ] in
  let med_ok =
    W.record_failure ~session_id:"med-wire2-s1" ~route:"med-wire2-r1"
      ~problem:"media-limit" ~message:"max 1 images"
      ~sent:(med_sent 3 0 0 0, 12)
  in
  let med_bounded, (med_counts, med_bytes) =
    W.bound_history ~session_id:"med-wire2-s1" ~route:"med-wire2-r1" med_h
  in
  p "med_wire_cap_bites"
    (Printf.sprintf "ok=%b %s counts i=%d bytes=%d" med_ok
       (med_hist_s med_bounded) med_counts.image med_bytes);
  let med_ok =
    W.record_failure ~session_id:"med-wire2-s2" ~route:"med-wire2-r2"
      ~problem:"payload-too-large" ~message:"big"
      ~sent:(med_sent 3 0 0 0, 9)
  in
  let med_bounded, (med_counts, med_bytes) =
    W.bound_history ~session_id:"med-wire2-s2" ~route:"med-wire2-r2" med_h
  in
  p "med_wire_payload_bites"
    (Printf.sprintf "ok=%b %s counts i=%d bytes=%d" med_ok
       (med_hist_s med_bounded) med_counts.image med_bytes)
'''

rattle_body = r'''
    use crate::media_limit as ml;
    use crate::media_limit_wire as wire;
    use crate::message::{AssistantContent, Base, LocationRef, Message,
                         ModelRef, ShellOutput, ToolContent, ToolState,
                         CompactionStatus};
    use crate::message_value::MessageJson;
    use crate::mime;

    fn kinds_s(ks: &[ml::Kind]) -> Vec<u8> {
        let mut out = Vec::new();
        for (i, k) in ks.iter().enumerate() {
            if i > 0 {
                out.push(b',');
            }
            out.extend_from_slice(&ml::kind_name(*k));
        }
        out
    }
    fn opt_i(v: Option<i64>) -> Vec<u8> {
        match v {
            None => Vec::from(b"None".as_slice()),
            Some(n) => format!("{}", n).into_bytes(),
        }
    }
    fn esc(s: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        for &c in s {
            match c {
                b'\\' => out.extend_from_slice(b"\\\\"),
                b'\n' => out.extend_from_slice(b"\\n"),
                b'\r' => out.extend_from_slice(b"\\r"),
                c => out.push(c),
            }
        }
        out
    }
    fn join(parts: &[Vec<u8>], sep: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        for (i, part) in parts.iter().enumerate() {
            if i > 0 {
                out.extend_from_slice(sep);
            }
            out.extend_from_slice(part);
        }
        out
    }

    for (i, msg) in med_parse_cases.iter().enumerate() {
        let (ks, mx) = ml::parse_media_count_limit(msg);
        let mut summary = vec![b'['];
        summary.extend_from_slice(&kinds_s(&ks));
        summary.extend_from_slice(b"] max=");
        summary.extend_from_slice(&opt_i(mx));
        p(&format!("med_parse_{}", i), &summary);
    }
    for (i, m) in med_essence_cases.iter().enumerate() {
        p(&format!("med_essence_{}", i), &mime::essence(m));
    }
    for (i, m) in med_kind_cases.iter().enumerate() {
        let name = |k: Option<ml::Kind>| match k {
            None => Vec::from(b"None".as_slice()),
            Some(k) => ml::kind_name(k),
        };
        let mut summary = Vec::from(b"media=".as_slice());
        summary.extend_from_slice(&name(ml::media_kind(m)));
        summary.extend_from_slice(b" modality=");
        summary.extend_from_slice(&name(ml::mime_to_modality(m)));
        p(&format!("med_kind_{}", i), &summary);
    }
    for (i, (mime, name)) in med_note_cases.iter().enumerate() {
        p(&format!("med_note_{}", i), &ml::removed_note(mime, *name));
    }
    for n in &med_bytes_cases {
        let summary = format!(
            "base64={} bytes={} remote={}",
            ml::media_bytes(&ml::MediaSource::Base64(vec![b'a'; *n])),
            ml::media_bytes(&ml::MediaSource::Bytes(vec![b'a'; *n])),
            ml::media_bytes(&ml::MediaSource::Remote)
        );
        p(&format!("med_bytes_{}", n), summary.as_bytes());
    }
    // measure / bound scenarios; big payloads are vec lengths
    // (media_bytes only reads lengths)
    fn mib(n: usize) -> Vec<u8> {
        vec![b'a'; n * 1024 * 1024]
    }
    fn img_mib(n: usize) -> ml::Part {
        ml::Part::Media {
            mime: Vec::from(b"image/png".as_slice()),
            name: None,
            source: ml::MediaSource::Base64(mib(n)),
        }
    }
    fn img_remote() -> ml::Part {
        ml::Part::Media {
            mime: Vec::from(b"image/png".as_slice()),
            name: Some(Vec::from(b"r.png".as_slice())),
            source: ml::MediaSource::Remote,
        }
    }
    fn media_part(mime: &[u8], size: usize) -> ml::Part {
        ml::Part::Media {
            mime: Vec::from(mime),
            name: None,
            source: ml::MediaSource::Base64(vec![b'a'; size]),
        }
    }
    fn msg(role: &[u8], content: Vec<ml::Part>) -> ml::Message {
        ml::Message {
            role: Vec::from(role),
            content,
        }
    }
    fn part_s(part: &ml::Part) -> Vec<u8> {
        match part {
            ml::Part::Text(t) => {
                let mut out = Vec::from(b"T:".as_slice());
                out.extend_from_slice(&esc(t));
                out
            }
            ml::Part::Media { mime, name, source } => {
                let mut out = Vec::from(b"M:".as_slice());
                out.extend_from_slice(mime);
                out.extend_from_slice(
                    format!(":{}:", ml::media_bytes(source)).as_bytes(),
                );
                match name {
                    None => out.push(b'-'),
                    Some(n) => out.extend_from_slice(n),
                }
                out
            }
            ml::Part::ToolResult(items) => {
                let rendered: Vec<Vec<u8>> = items
                    .iter()
                    .map(|item| match item {
                        ml::ToolContent::Text(t) => {
                            let mut out = Vec::from(b"t:".as_slice());
                            out.extend_from_slice(&esc(t));
                            out
                        }
                        ml::ToolContent::File { uri, mime, name } => {
                            let mut out = Vec::from(b"f:".as_slice());
                            out.extend_from_slice(mime);
                            out.push(b':');
                            if uri.len() < 60 {
                                out.extend_from_slice(uri);
                            } else {
                                out.extend_from_slice(
                                    format!("len{}", uri.len()).as_bytes(),
                                );
                            }
                            out.push(b':');
                            match name {
                                None => out.push(b'-'),
                                Some(n) => out.extend_from_slice(n),
                            }
                            out
                        }
                    })
                    .collect();
                let mut out = Vec::from(b"R[".as_slice());
                out.extend_from_slice(&join(&rendered, b","));
                out.push(b']');
                out
            }
        }
    }
    fn msgs_s(ms: &[ml::Message]) -> Vec<u8> {
        let rendered: Vec<Vec<u8>> = ms
            .iter()
            .map(|m| {
                let parts: Vec<Vec<u8>> =
                    m.content.iter().map(part_s).collect();
                let mut out = m.role.clone();
                out.push(b'[');
                out.extend_from_slice(&join(&parts, b","));
                out.push(b']');
                out
            })
            .collect();
        join(&rendered, b" | ")
    }
    fn win(trigger: i64, target: i64) -> ml::Window {
        ml::Window { trigger, target }
    }
    fn show_bound(label: &str, overrides: Option<&ml::Bounds>, ms: &[ml::Message]) {
        let (counts, bytes) = ml::measure_media(ms);
        p(
            &format!("med_bound_{}_measure", label),
            format!(
                "i={} p={} v={} a={} bytes={}",
                counts.image, counts.pdf, counts.video, counts.audio, bytes
            )
            .as_bytes(),
        );
        p(
            &format!("med_bound_{}", label),
            &msgs_s(&ml::bound_media(ms, overrides)),
        );
    }
    show_bound("empty", None, &[]);
    show_bound("img_25", None, &[msg(b"user", vec![img_mib(25)])]);
    show_bound("img_26", None, &[msg(b"user", vec![img_mib(26)])]);
    show_bound(
        "img_10x3",
        None,
        &[msg(b"user", vec![img_mib(10), img_mib(10), img_mib(10)])],
    );
    show_bound(
        "img_15_10",
        None,
        &[msg(b"user", vec![img_mib(15), img_mib(10)])],
    );
    show_bound(
        "img_15_11",
        None,
        &[msg(b"user", vec![img_mib(15), img_mib(11)])],
    );
    show_bound(
        "remote_prefix",
        None,
        &[msg(
            b"user",
            vec![img_remote(), img_mib(10), img_mib(10), img_mib(10)],
        )],
    );
    show_bound(
        "system_user",
        None,
        &[
            msg(b"system", vec![img_mib(20)]),
            msg(b"user", vec![img_mib(20)]),
        ],
    );
    show_bound(
        "user_system_user",
        None,
        &[
            msg(b"user", vec![img_mib(10)]),
            msg(b"system", vec![img_mib(20)]),
            msg(b"user", vec![img_mib(10)]),
        ],
    );
    show_bound(
        "audio5",
        None,
        &[msg(
            b"user",
            (0..5).map(|_| media_part(b"audio/mpeg", 10)).collect(),
        )],
    );
    show_bound(
        "video3x25",
        None,
        &[msg(
            b"user",
            vec![
                media_part(b"video/mp4", 25 * 1024 * 1024),
                media_part(b"video/mp4", 25 * 1024 * 1024),
                media_part(b"video/mp4", 25 * 1024 * 1024),
            ],
        )],
    );
    show_bound(
        "av_mix",
        None,
        &[msg(
            b"user",
            (0..3)
                .map(|_| media_part(b"audio/mpeg", 10))
                .chain((0..3).map(|_| media_part(b"video/mp4", 10)))
                .collect(),
        )],
    );
    show_bound(
        "av_exact",
        None,
        &[msg(
            b"user",
            (0..4)
                .map(|_| media_part(b"audio/mpeg", 15 * 1024 * 1024))
                .collect(),
        )],
    );
    show_bound(
        "pdf30",
        None,
        &[msg(
            b"user",
            vec![media_part(b"application/pdf", 30 * 1024 * 1024)],
        )],
    );
    show_bound(
        "unknown",
        None,
        &[msg(
            b"user",
            vec![media_part(b"text/plain", 30 * 1024 * 1024), img_mib(1)],
        )],
    );
    show_bound(
        "toolfile",
        None,
        &[
            msg(
                b"assistant",
                vec![ml::Part::ToolResult(vec![
                    ml::ToolContent::Text(Vec::from(b"hi".as_slice())),
                    ml::ToolContent::File {
                        uri: {
                            let mut uri =
                                Vec::from(b"data:image/png;base64,".as_slice());
                            uri.extend_from_slice(&mib(20));
                            uri
                        },
                        mime: Vec::from(b"image/png".as_slice()),
                        name: Some(Vec::from(b"t.png".as_slice())),
                    },
                    ml::ToolContent::File {
                        uri: Vec::from(b"https://x/y.png".as_slice()),
                        mime: Vec::from(b"image/png".as_slice()),
                        name: None,
                    },
                ])],
            ),
            msg(b"user", vec![img_mib(10)]),
        ],
    );
    show_bound(
        "ov_count",
        Some(&ml::Bounds {
            counts: vec![(ml::Kind::Image, win(2, 1))],
            total_bytes: None,
        }),
        &[msg(
            b"user",
            vec![
                media_part(b"image/png", 5),
                media_part(b"image/png", 5),
                media_part(b"image/png", 5),
            ],
        )],
    );
    show_bound(
        "ov_count0",
        Some(&ml::Bounds {
            counts: vec![(ml::Kind::Image, win(0, 0))],
            total_bytes: None,
        }),
        &[msg(b"user", vec![img_remote(), media_part(b"image/png", 5)])],
    );
    show_bound(
        "ov_total",
        Some(&ml::Bounds {
            counts: Vec::new(),
            total_bytes: Some(win(10, 5)),
        }),
        &[msg(
            b"user",
            vec![
                media_part(b"image/png", 4),
                media_part(b"application/pdf", 4),
                media_part(b"text/plain", 100),
                media_part(b"audio/mpeg", 4),
            ],
        )],
    );
    show_bound(
        "ov_dup",
        Some(&ml::Bounds {
            counts: vec![(ml::Kind::Image, win(1, 1)), (ml::Kind::Image, win(0, 0))],
            total_bytes: None,
        }),
        &[msg(
            b"user",
            vec![media_part(b"image/png", 5), media_part(b"image/png", 5)],
        )],
    );
    show_bound(
        "ov_remote_total",
        Some(&ml::Bounds {
            counts: Vec::new(),
            total_bytes: Some(win(10, 5)),
        }),
        &[msg(
            b"user",
            vec![
                img_remote(),
                media_part(b"image/png", 8),
                media_part(b"image/png", 8),
            ],
        )],
    );
    show_bound(
        "ov_pdf",
        Some(&ml::Bounds {
            counts: vec![(ml::Kind::Pdf, win(1, 1))],
            total_bytes: None,
        }),
        &[msg(
            b"user",
            vec![
                media_part(b"application/pdf", 5),
                media_part(b"application/pdf", 5),
            ],
        )],
    );
    show_bound(
        "measure_roles",
        None,
        &[
            msg(b"system", vec![img_mib(1)]),
            msg(
                b"assistant",
                vec![ml::Part::ToolResult(vec![
                    ml::ToolContent::File {
                        uri: Vec::from(
                            b"data:application/pdf;base64,AAAA".as_slice(),
                        ),
                        mime: Vec::from(b"application/pdf".as_slice()),
                        name: None,
                    },
                    ml::ToolContent::File {
                        uri: Vec::from(b"file:///x.pdf".as_slice()),
                        mime: Vec::from(b"application/pdf".as_slice()),
                        name: None,
                    },
                    ml::ToolContent::File {
                        uri: Vec::from(b"datax".as_slice()),
                        mime: Vec::from(b"video/mp4".as_slice()),
                        name: None,
                    },
                    ml::ToolContent::Text(Vec::from(b"t".as_slice())),
                ])],
            ),
            msg(
                b"user",
                vec![
                    ml::Part::Text(Vec::from(b"x".as_slice())),
                    media_part(b"audio/mpeg", 7),
                ],
            ),
        ],
    );
    // replace_media direct
    let mut seen: Vec<Vec<u8>> = Vec::new();
    let replaced = ml::replace_media(
        &[
            msg(b"system", vec![img_mib(1)]),
            msg(
                b"user",
                vec![
                    media_part(b"image/png", 5),
                    ml::Part::Text(Vec::from(b"keep".as_slice())),
                ],
            ),
            msg(
                b"assistant",
                vec![ml::Part::ToolResult(vec![
                    ml::ToolContent::File {
                        uri: Vec::from(b"data:x".as_slice()),
                        mime: Vec::from(b"video/mp4".as_slice()),
                        name: Some(Vec::from(b"v".as_slice())),
                    },
                    ml::ToolContent::Text(Vec::from(b"t".as_slice())),
                ])],
            ),
        ],
        &mut |mime: &[u8], name: Option<&[u8]>, size: i64| {
            let mut entry = Vec::from(mime);
            entry.push(b'/');
            match name {
                None => entry.push(b'-'),
                Some(n) => entry.extend_from_slice(n),
            }
            entry.extend_from_slice(format!("/{}", size).as_bytes());
            seen.push(entry);
            if mime == b"image/png" {
                Some(Vec::from(b"REPLACED".as_slice()))
            } else {
                None
            }
        },
    );
    p("med_replace_seen", &join(&seen, b";"));
    p("med_replace_out", &msgs_s(&replaced));
    // to_window / merge_counts / next_cap
    for (i, t) in med_window_cases.iter().enumerate() {
        let w = ml::to_window(*t);
        p(
            &format!("med_window_{}", i),
            format!("{} -> {}/{}", t, w.trigger, w.target).as_bytes(),
        );
    }
    fn counts_s(counts: Option<&[(ml::Kind, ml::Window)]>) -> Vec<u8> {
        match counts {
            None => Vec::from(b"None".as_slice()),
            Some(cs) => {
                let rendered: Vec<Vec<u8>> = cs
                    .iter()
                    .map(|(k, w)| {
                        let mut out = ml::kind_name(*k);
                        out.extend_from_slice(
                            format!(":{}/{}", w.trigger, w.target).as_bytes(),
                        );
                        out
                    })
                    .collect();
                let mut out = vec![b'['];
                out.extend_from_slice(&join(&rendered, b","));
                out.push(b']');
                out
            }
        }
    }
    let merge_cases: Vec<(
        Option<Vec<(ml::Kind, ml::Window)>>,
        Option<Vec<(ml::Kind, ml::Window)>>,
    )> = vec![
        (None, None),
        (None, Some(vec![(ml::Kind::Image, win(3, 3))])),
        (Some(vec![(ml::Kind::Image, win(3, 3))]), None),
        (
            Some(vec![(ml::Kind::Image, win(5, 5))]),
            Some(vec![(ml::Kind::Image, win(3, 3))]),
        ),
        (
            Some(vec![(ml::Kind::Image, win(3, 3))]),
            Some(vec![(ml::Kind::Image, win(5, 5))]),
        ),
        (
            Some(vec![(ml::Kind::Image, win(3, 3))]),
            Some(vec![(ml::Kind::Image, win(3, 3))]),
        ),
        (
            Some(vec![(ml::Kind::Image, win(5, 5)), (ml::Kind::Pdf, win(9, 9))]),
            Some(vec![(ml::Kind::Pdf, win(4, 4)), (ml::Kind::Image, win(6, 6))]),
        ),
        (Some(Vec::new()), Some(vec![(ml::Kind::Image, win(3, 3))])),
        (Some(vec![(ml::Kind::Image, win(3, 3))]), Some(Vec::new())),
    ];
    for (i, (r, s)) in merge_cases.iter().enumerate() {
        let merged = ml::merge_counts(
            r.as_ref().map(|v| v.as_slice()),
            s.as_ref().map(|v| v.as_slice()),
        );
        let mut summary = counts_s(r.as_ref().map(|v| v.as_slice()));
        summary.extend_from_slice(b" + ");
        summary.extend_from_slice(&counts_s(s.as_ref().map(|v| v.as_slice())));
        summary.extend_from_slice(b" = ");
        summary.extend_from_slice(&counts_s(
            merged.as_ref().map(|v| v.as_slice()),
        ));
        p(&format!("med_merge_{}", i), &summary);
    }
    for (i, (count, mx, prev)) in med_next_cases.iter().enumerate() {
        let update = match ml::next_cap(*count, *mx, *prev) {
            None => Vec::from(b"None".as_slice()),
            Some(ml::CapUpdate::Reuse) => Vec::from(b"Reuse".as_slice()),
            Some(ml::CapUpdate::Explicit(n)) => {
                format!("Explicit {}", n).into_bytes()
            }
            Some(ml::CapUpdate::Halved(n)) => {
                format!("Halved {}", n).into_bytes()
            }
        };
        let mut summary = format!("count={} max=", count).into_bytes();
        summary.extend_from_slice(&opt_i(*mx));
        summary.extend_from_slice(format!(" prev={} -> ", prev).as_bytes());
        summary.extend_from_slice(&update);
        p(&format!("med_next_{}", i), &summary);
    }
    // service
    fn bounds_s(bounds: &Option<ml::Bounds>) -> Vec<u8> {
        match bounds {
            None => Vec::from(b"None".as_slice()),
            Some(b) => {
                let mut out = Vec::from(b"counts=".as_slice());
                out.extend_from_slice(&counts_s(Some(&b.counts)));
                out.extend_from_slice(b" total=");
                match b.total_bytes {
                    None => out.extend_from_slice(b"None"),
                    Some(w) => out.extend_from_slice(
                        format!("{}/{}", w.trigger, w.target).as_bytes(),
                    ),
                }
                out
            }
        }
    }
    fn sent(image: i64, pdf: i64, video: i64, audio: i64) -> ml::Counts {
        ml::Counts {
            image,
            pdf,
            video,
            audio,
        }
    }
    let mut svc = ml::make_service();
    let route = ml::route_key(b"prov", b"m1", None);
    let route2 = ml::route_key(b"prov", b"m1", Some(b"https://x".as_slice()));
    let mut summary = route.clone();
    summary.extend_from_slice(b" | ");
    summary.extend_from_slice(&route2);
    p("med_route", &summary);
    p("med_svc0_bounds", &bounds_s(&ml::bounds(&svc, b"s1", &route)));
    let r = ml::record_count_failure(
        &mut svc,
        b"s1",
        &route,
        b"max 3 images",
        &sent(10, 0, 0, 0),
    );
    p("med_svc1_record", format!("{}", r).as_bytes());
    p("med_svc1_s1", &bounds_s(&ml::bounds(&svc, b"s1", &route)));
    p("med_svc1_s2", &bounds_s(&ml::bounds(&svc, b"s2", &route)));
    p(
        "med_svc1_other_route",
        &bounds_s(&ml::bounds(&svc, b"s1", &route2)),
    );
    let r = ml::record_count_failure(
        &mut svc,
        b"s1",
        &route,
        b"max 5 images",
        &sent(10, 0, 0, 0),
    );
    p("med_svc2_reuse", format!("{}", r).as_bytes());
    p("med_svc2_s1", &bounds_s(&ml::bounds(&svc, b"s1", &route)));
    let r = ml::record_count_failure(
        &mut svc,
        b"s3",
        &route2,
        b"max 3 images per turn",
        &sent(10, 0, 0, 0),
    );
    p("med_svc3_scoped", format!("{}", r).as_bytes());
    p("med_svc3_s3", &bounds_s(&ml::bounds(&svc, b"s3", &route2)));
    p("med_svc3_s4", &bounds_s(&ml::bounds(&svc, b"s4", &route2)));
    for (label, message) in [
        ("per_turn", b"max 3 images per turn".as_slice()),
        ("per_message", b"max 3 images per message".as_slice()),
        ("per_turns", b"max 3 images per turns".as_slice()),
        ("per_2space", b"max 3 images per  turn".as_slice()),
        ("PER_TURN", b"MAX 3 IMAGES PER TURN".as_slice()),
        ("per_turn_x", b"max 3 images per turnx".as_slice()),
    ] {
        let mut svc = ml::make_service();
        let ok = ml::record_count_failure(
            &mut svc,
            b"a",
            b"r",
            message,
            &sent(10, 0, 0, 0),
        );
        let mut summary = format!("ok={} other-session=", ok).into_bytes();
        summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"b", b"r")));
        p(&format!("med_scoped_{}", label), &summary);
    }
    let mut svc = ml::make_service();
    let r = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"too many images",
        &sent(10, 0, 0, 0),
    );
    p("med_svc4_halved", format!("{}", r).as_bytes());
    let mut summary = Vec::from(b"s1 ".as_slice());
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s1", b"r")));
    summary.extend_from_slice(b" s2 ");
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s2", b"r")));
    p("med_svc4_bounds", &summary);
    let r = ml::record_count_failure(
        &mut svc,
        b"s9",
        b"r2",
        b"max 3 images",
        &sent(0, 5, 0, 0),
    );
    p("med_svc5_sent0", format!("{}", r).as_bytes());
    p("med_svc5_bounds", &bounds_s(&ml::bounds(&svc, b"s9", b"r2")));
    let mut svc = ml::make_service();
    let r = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"limit of 2",
        &sent(4, 4, 0, 1),
    );
    p("med_svc6_allkinds", format!("{}", r).as_bytes());
    p("med_svc6_s2", &bounds_s(&ml::bounds(&svc, b"s2", b"r")));
    let mut svc = ml::make_service();
    for (i, n) in [0i64, -5, 100, 50, 1000, 1, 1].iter().enumerate() {
        let ok = ml::record_payload_failure(&mut svc, b"s1", b"r", *n);
        let mut summary = format!("{} -> {} bounds ", n, ok).into_bytes();
        summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s1", b"r")));
        p(&format!("med_payload_{}", i), &summary);
    }
    let mut svc = ml::make_service();
    ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"too many images",
        &sent(10, 0, 0, 0),
    );
    ml::record_payload_failure(&mut svc, b"s1", b"r", 100);
    p(
        "med_svc7_counts_payload",
        &bounds_s(&ml::bounds(&svc, b"s1", b"r")),
    );
    ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"too many pdfs",
        &sent(0, 8, 0, 0),
    );
    p("med_svc7_pdf", &bounds_s(&ml::bounds(&svc, b"s1", b"r")));
    let mut svc = ml::make_service();
    ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"max 3 images",
        &sent(10, 0, 0, 0),
    );
    ml::record_payload_failure(&mut svc, b"s1", b"r", 100);
    ml::clear_session(&mut svc, b"s1");
    let mut summary = Vec::from(b"s1 ".as_slice());
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s1", b"r")));
    summary.extend_from_slice(b" s2 ");
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s2", b"r")));
    p("med_svc8_cleared", &summary);
    let mut svc = ml::make_service();
    let r = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"max 10 images",
        &sent(10, 0, 0, 0),
    );
    p("med_svc9_halved_from_max", format!("{}", r).as_bytes());
    p("med_svc9_bounds", &bounds_s(&ml::bounds(&svc, b"s1", b"r")));
    let r = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"too many images",
        &sent(1, 0, 0, 0),
    );
    p("med_svc9_count1", format!("{}", r).as_bytes());
    p("med_svc9_bounds2", &bounds_s(&ml::bounds(&svc, b"s1", b"r")));
    let mut svc = ml::make_service();
    let r1 = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"max 5 images",
        &sent(10, 0, 0, 0),
    );
    let mut summary = format!("{} ", r1).into_bytes();
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s2", b"r")));
    p("med_svcX_r1", &summary);
    let r2 = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"max 3 images",
        &sent(10, 0, 0, 0),
    );
    let mut summary = format!("{} ", r2).into_bytes();
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s2", b"r")));
    p("med_svcX_r2", &summary);
    let r3 = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"too many images",
        &sent(10, 0, 0, 0),
    );
    let mut summary = format!("{} ", r3).into_bytes();
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s1", b"r")));
    p("med_svcX_r3", &summary);
    let r4 = ml::record_count_failure(
        &mut svc,
        b"s1",
        b"r",
        b"max 2 images per turn",
        &sent(10, 0, 0, 0),
    );
    let mut summary = format!("{} s1=", r4).into_bytes();
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s1", b"r")));
    summary.extend_from_slice(b" s2=");
    summary.extend_from_slice(&bounds_s(&ml::bounds(&svc, b"s2", b"r")));
    p("med_svcX_r4", &summary);
    ml::clear_session(&mut svc, b"nobody");
    p(
        "med_svcX_clear_unknown",
        &bounds_s(&ml::bounds(&svc, b"s1", b"r")),
    );
    // wire; the caller-held service replaces the oracle global
    fn base() -> Base {
        Base {
            id: Vec::from(b"m1".as_slice()),
            metadata: None,
            time_created: 0,
        }
    }
    fn att(fields: Vec<(Vec<u8>, MessageJson)>) -> MessageJson {
        MessageJson::Object(fields)
    }
    fn sfield(k: &[u8], v: &[u8]) -> (Vec<u8>, MessageJson) {
        (Vec::from(k), MessageJson::String(Vec::from(v)))
    }
    let mut summary = wire::route(b"p", b"m", b"");
    summary.extend_from_slice(b" | ");
    summary.extend_from_slice(&wire::route(b"p", b"m", b"https://x"));
    p("med_wire_route", &summary);
    p(
        "med_wire_recoveries",
        format!("{}", wire::MAX_MEDIA_RECOVERIES).as_bytes(),
    );
    for (i, problem) in med_recoverable_cases.iter().enumerate() {
        p(
            &format!("med_recoverable_{}", i),
            format!("{}", wire::recoverable(problem)).as_bytes(),
        );
    }
    let attach_cases: Vec<MessageJson> = vec![
        att(vec![
            sfield(b"mime", b"image/png"),
            sfield(b"data", b"AAAA"),
            sfield(b"name", b"a.png"),
        ]),
        att(vec![sfield(b"mime", b"image/png")]),
        att(vec![sfield(b"data", b"AAAA")]),
        att(vec![
            (Vec::from(b"mime".as_slice()), MessageJson::Int(3)),
            sfield(b"data", b"AAAA"),
        ]),
        att(vec![
            sfield(b"mime", b"image/png"),
            (Vec::from(b"data".as_slice()), MessageJson::Int(3)),
        ]),
        att(vec![
            sfield(b"mime", b"image/png"),
            (Vec::from(b"name".as_slice()), MessageJson::Bool(true)),
        ]),
        att(vec![
            sfield(b"mime", b"image/png"),
            sfield(b"mime", b"text/plain"),
            sfield(b"data", b"AA"),
        ]),
        MessageJson::String(Vec::from(b"x".as_slice())),
        MessageJson::Array(Vec::new()),
        MessageJson::Null,
        att(Vec::new()),
    ];
    for (i, j) in attach_cases.iter().enumerate() {
        let summary = match wire::attachment_part(j) {
            None => Vec::from(b"None".as_slice()),
            Some(part) => part_s(&part),
        };
        p(&format!("med_attach_{}", i), &summary);
    }
    fn hist_s(h: &[Message]) -> Vec<u8> {
        let rendered: Vec<Vec<u8>> = h
            .iter()
            .map(|message| match message {
                Message::User { text, files, .. } => {
                    let mut out = Vec::from(b"U[".as_slice());
                    out.extend_from_slice(&esc(text));
                    out.extend_from_slice(b"|files=");
                    match files {
                        None => out.extend_from_slice(b"none"),
                        Some(fs) => out
                            .extend_from_slice(format!("{}", fs.len()).as_bytes()),
                    }
                    out.push(b']');
                    out
                }
                Message::Assistant { content, .. } => {
                    let items: Vec<Vec<u8>> = content
                        .iter()
                        .map(|item| match item {
                            AssistantContent::Text { text, .. } => {
                                let mut out = Vec::from(b"text:".as_slice());
                                out.extend_from_slice(&esc(text));
                                out
                            }
                            AssistantContent::Reasoning { .. } => {
                                Vec::from(b"reasoning".as_slice())
                            }
                            AssistantContent::Compaction { .. } => {
                                Vec::from(b"compaction".as_slice())
                            }
                            AssistantContent::Tool { state, .. } => {
                                let mut out = Vec::from(b"tool:".as_slice());
                                out.extend_from_slice(
                                    &crate::message::tool_state_status(state),
                                );
                                out
                            }
                        })
                        .collect();
                    let mut out = Vec::from(b"A[".as_slice());
                    out.extend_from_slice(&join(&items, b","));
                    out.push(b']');
                    out
                }
                Message::System { text, .. } => {
                    let mut out = Vec::from(b"Sys[".as_slice());
                    out.extend_from_slice(&esc(text));
                    out.push(b']');
                    out
                }
                Message::Synthetic { text, .. } => {
                    let mut out = Vec::from(b"Syn[".as_slice());
                    out.extend_from_slice(&esc(text));
                    out.push(b']');
                    out
                }
                Message::AgentSelected { .. } => {
                    Vec::from(b"AgentSel".as_slice())
                }
                Message::ModelSelected { .. } => {
                    Vec::from(b"ModelSel".as_slice())
                }
                Message::Idle { .. } => Vec::from(b"Idle".as_slice()),
                Message::Compaction { .. } => {
                    Vec::from(b"Compaction".as_slice())
                }
                Message::LocationSwitched { location, .. } => {
                    let mut out = Vec::from(b"Loc[".as_slice());
                    out.extend_from_slice(&esc(&location.directory));
                    out.push(b']');
                    out
                }
                Message::Skill { text, .. } => {
                    let mut out = Vec::from(b"Skill[".as_slice());
                    out.extend_from_slice(&esc(text));
                    out.push(b']');
                    out
                }
                Message::Shell { command, output, .. } => {
                    let mut out = Vec::from(b"Shell[".as_slice());
                    out.extend_from_slice(&esc(command));
                    out.push(b'|');
                    match output {
                        None => out.push(b'-'),
                        Some(o) => out.extend_from_slice(&esc(&o.output)),
                    }
                    out.push(b']');
                    out
                }
            })
            .collect();
        join(&rendered, b" | ")
    }
    fn assistant(content: Vec<AssistantContent>) -> Message {
        Message::Assistant {
            base: base(),
            agent: Vec::from(b"a".as_slice()),
            model: ModelRef {
                id: Vec::from(b"m".as_slice()),
                provider_id: Vec::from(b"p".as_slice()),
                variant: None,
            },
            credential_id: None,
            content,
            snapshot: None,
            finish: None,
            raw_finish: None,
            native: None,
            cost: None,
            tokens: None,
            error: None,
            retry: None,
            time_first_token: None,
            time_streamed: None,
            time_completed: None,
        }
    }
    fn tool(state: ToolState) -> AssistantContent {
        AssistantContent::Tool {
            id: Vec::from(b"t1".as_slice()),
            name: Vec::from(b"read".as_slice()),
            executed: None,
            native: None,
            state,
            time_created: 0,
            time_ran: None,
            time_completed: None,
        }
    }
    fn err() -> crate::message::Error {
        crate::message::Error {
            type_: Vec::from(b"x".as_slice()),
            message: Vec::from(b"boom".as_slice()),
            status: None,
            retry_after_ms: None,
        }
    }
    let history_all: Vec<Message> = vec![
        Message::User {
            base: base(),
            text: Vec::from(b"look".as_slice()),
            files: Some(vec![
                att(vec![
                    sfield(b"mime", b"image/png"),
                    sfield(b"data", b"AAAA"),
                    sfield(b"name", b"a.png"),
                ]),
                att(vec![sfield(b"data", b"BBBB")]),
                att(vec![sfield(b"mime", b"application/pdf")]),
            ]),
            agents: None,
            skills: None,
        },
        Message::User {
            base: base(),
            text: Vec::new(),
            files: Some(Vec::new()),
            agents: None,
            skills: None,
        },
        Message::User {
            base: base(),
            text: Vec::from(b"plain".as_slice()),
            files: None,
            agents: None,
            skills: None,
        },
        Message::Synthetic {
            base: base(),
            text: Vec::from(b"syn".as_slice()),
            description: None,
        },
        Message::System {
            base: base(),
            text: Vec::from(b"sys".as_slice()),
            description: Some(Vec::from(b"d".as_slice())),
        },
        assistant(vec![
            AssistantContent::Text {
                text: Vec::from(b"hi".as_slice()),
                native: None,
            },
            AssistantContent::Reasoning {
                text: Vec::from(b"think".as_slice()),
                native: None,
                time_created: None,
                time_completed: None,
            },
            AssistantContent::Compaction {
                provider: Vec::from(b"p".as_slice()),
                id: None,
                encrypted: None,
                text: Some(Vec::from(b"c".as_slice())),
            },
            tool(ToolState::Streaming {
                input: Vec::from(b"{}".as_slice()),
            }),
            tool(ToolState::Running {
                input: Vec::new(),
                metadata: Vec::new(),
                data: None,
            }),
            tool(ToolState::Completed {
                input: Vec::new(),
                content: vec![
                    ToolContent::Text {
                        text: Vec::from(b"out".as_slice()),
                    },
                    ToolContent::File {
                        uri: Vec::from(b"data:image/png;base64,AAAA".as_slice()),
                        mime: Vec::from(b"image/png".as_slice()),
                        name: Some(Vec::from(b"f.png".as_slice())),
                    },
                ],
                metadata: None,
            }),
            tool(ToolState::Error {
                input: Vec::new(),
                error: err(),
                content: Some(vec![ToolContent::Text {
                    text: Vec::from(b"partial".as_slice()),
                }]),
                metadata: None,
            }),
            tool(ToolState::Error {
                input: Vec::new(),
                error: err(),
                content: None,
                metadata: None,
            }),
        ]),
        Message::Skill {
            base: base(),
            skill: Vec::from(b"sk".as_slice()),
            name: Vec::from(b"n".as_slice()),
            text: Vec::from(b"skilltext".as_slice()),
        },
        Message::Shell {
            base: base(),
            shell_id: Vec::from(b"sh1".as_slice()),
            command: Vec::from(b"ls".as_slice()),
            status: Vec::from(b"completed".as_slice()),
            exit: Some(0.0),
            output: Some(ShellOutput {
                output: Vec::from(b"file.txt".as_slice()),
                cursor: 0,
                size: 8,
                truncated: false,
            }),
            time_completed: None,
        },
        Message::Shell {
            base: base(),
            shell_id: Vec::from(b"sh2".as_slice()),
            command: Vec::from(b"pwd".as_slice()),
            status: Vec::from(b"running".as_slice()),
            exit: None,
            output: None,
            time_completed: None,
        },
        Message::LocationSwitched {
            base: base(),
            location: LocationRef {
                directory: Vec::from(b"/tmp/x".as_slice()),
                workspace_id: None,
            },
            project_id: None,
            subpath: None,
            previous: None,
        },
        Message::AgentSelected {
            base: base(),
            agent: Vec::from(b"a2".as_slice()),
            previous: None,
        },
        Message::ModelSelected {
            base: base(),
            model: ModelRef {
                id: Vec::from(b"m2".as_slice()),
                provider_id: Vec::from(b"p".as_slice()),
                variant: None,
            },
            previous: None,
        },
        Message::Idle {
            base: base(),
            outcome: Vec::from(b"done".as_slice()),
            error: None,
        },
        Message::Compaction {
            base: base(),
            reason: Vec::from(b"auto".as_slice()),
            status: CompactionStatus::Completed {
                model: None,
                credential_id: None,
                native_messages: None,
                native_extra: Vec::new(),
                summary: Vec::from(b"sum".as_slice()),
                cost: None,
                tokens: None,
            },
        },
    ];
    p("med_of_history", &msgs_s(&wire::of_history(&history_all)));
    let (counts, bytes) = wire::measure_history(&history_all);
    p(
        "med_measure_history",
        format!(
            "i={} p={} v={} a={} bytes={}",
            counts.image, counts.pdf, counts.video, counts.audio, bytes
        )
        .as_bytes(),
    );
    for (i, t) in med_is_note_cases.iter().enumerate() {
        p(
            &format!("med_is_note_{}", i),
            format!("{}", wire::is_removed_note(t)).as_bytes(),
        );
    }
    let bounded = vec![
        msg(
            b"user",
            vec![
                ml::Part::Text(Vec::from(b"[This one]".as_slice())),
                ml::Part::Text(Vec::from(b"ordinary".as_slice())),
                img_remote(),
            ],
        ),
        msg(
            b"assistant",
            vec![ml::Part::ToolResult(vec![
                ml::ToolContent::Text(Vec::from(b"[This tool note]".as_slice())),
                ml::ToolContent::Text(Vec::from(b"plain".as_slice())),
            ])],
        ),
        msg(b"user", Vec::new()),
    ];
    let rendered: Vec<Vec<u8>> = wire::removed_notes(&bounded)
        .iter()
        .map(|ns| {
            let escaped: Vec<Vec<u8>> = ns.iter().map(|n| esc(n)).collect();
            let mut out = vec![b'['];
            out.extend_from_slice(&join(&escaped, b";"));
            out.push(b']');
            out
        })
        .collect();
    p("med_removed_notes", &join(&rendered, b" | "));
    let notes: Vec<Vec<Vec<u8>>> = vec![
        vec![Vec::from(b"n1".as_slice()), Vec::from(b"n2".as_slice())],
        Vec::new(),
        vec![Vec::from(b"n3".as_slice())],
        vec![Vec::from(b"n4".as_slice())],
        vec![Vec::from(b"n5".as_slice())],
        vec![Vec::from(b"n6".as_slice())],
    ];
    let h: Vec<Message> = vec![
        Message::User {
            base: base(),
            text: Vec::from(b"hello".as_slice()),
            files: Some(vec![att(vec![
                sfield(b"mime", b"image/png"),
                sfield(b"data", b"AA"),
            ])]),
            agents: None,
            skills: None,
        },
        Message::User {
            base: base(),
            text: Vec::from(b"keep".as_slice()),
            files: None,
            agents: None,
            skills: None,
        },
        Message::User {
            base: base(),
            text: Vec::new(),
            files: None,
            agents: None,
            skills: None,
        },
        Message::Synthetic {
            base: base(),
            text: Vec::new(),
            description: None,
        },
        assistant(vec![AssistantContent::Text {
            text: Vec::from(b"ans".as_slice()),
            native: None,
        }]),
        Message::System {
            base: base(),
            text: Vec::from(b"sys".as_slice()),
            description: None,
        },
    ];
    match wire::append_notes(&h, &notes) {
        Ok(appended) => p("med_append_notes", &hist_s(&appended)),
        Err(e) => p("med_append_notes", &e),
    }
    match wire::append_notes(&h, &[vec![Vec::from(b"x".as_slice())]]) {
        Ok(_) => p("med_append_mismatch", b"no-raise"),
        Err(e) => {
            let mut summary = Vec::from(b"Invalid_argument ".as_slice());
            summary.extend_from_slice(&e);
            p("med_append_mismatch", &summary);
        }
    }
    // bound_history / record_failure; fresh caller-held service
    // with the oracle side's unique session/route ids
    let mut wire_svc = ml::make_service();
    fn big_user(n: usize) -> Message {
        Message::User {
            base: base(),
            text: Vec::from(b"pics".as_slice()),
            files: Some(
                (0..n)
                    .map(|_| {
                        att(vec![
                            sfield(b"mime", b"image/png"),
                            (
                                Vec::from(b"data".as_slice()),
                                MessageJson::String(mib(10)),
                            ),
                        ])
                    })
                    .collect(),
            ),
            agents: None,
            skills: None,
        }
    }
    let h = vec![big_user(3)];
    let (bounded, (counts, bytes)) =
        wire::bound_history(&wire_svc, b"med-wire-s1", b"med-wire-r1", &h);
    let mut summary = hist_s(&bounded);
    summary.extend_from_slice(
        format!(" counts i={} bytes={}", counts.image, bytes).as_bytes(),
    );
    p("med_bound_history_default", &summary);
    let ok = wire::record_failure(
        &mut wire_svc,
        b"med-wire-s1",
        b"med-wire-r1",
        b"media-limit",
        b"max 1 images",
        &(sent(3, 0, 0, 0), bytes),
    );
    p("med_record_failure_media", format!("{}", ok).as_bytes());
    let (bounded, (counts, bytes)) =
        wire::bound_history(&wire_svc, b"med-wire-s1", b"med-wire-r1", &h);
    let mut summary = hist_s(&bounded);
    summary.extend_from_slice(
        format!(" counts i={} bytes={}", counts.image, bytes).as_bytes(),
    );
    p("med_bound_history_capped", &summary);
    let ok = wire::record_failure(
        &mut wire_svc,
        b"med-wire-s2",
        b"med-wire-r2",
        b"payload-too-large",
        b"too big",
        &(sent(0, 0, 0, 0), 100),
    );
    p("med_record_failure_payload", format!("{}", ok).as_bytes());
    let ok = wire::record_failure(
        &mut wire_svc,
        b"med-wire-s2",
        b"med-wire-r2",
        b"rate-limit",
        b"slow",
        &(sent(0, 0, 0, 0), 100),
    );
    p("med_record_failure_other", format!("{}", ok).as_bytes());
    wire::clear_session(&mut wire_svc, b"med-wire-s1");
    let (bounded, (counts, _bytes)) =
        wire::bound_history(&wire_svc, b"med-wire-s1", b"med-wire-r1", &h);
    let mut summary = hist_s(&bounded);
    summary.extend_from_slice(format!(" counts i={}", counts.image).as_bytes());
    p("med_bound_history_cleared", &summary);
    fn small_user(n: usize) -> Message {
        Message::User {
            base: base(),
            text: Vec::from(b"pics".as_slice()),
            files: Some(
                (0..n)
                    .map(|_| {
                        att(vec![
                            sfield(b"mime", b"image/png"),
                            sfield(b"data", b"AAAA"),
                        ])
                    })
                    .collect(),
            ),
            agents: None,
            skills: None,
        }
    }
    let h = vec![small_user(3)];
    let ok = wire::record_failure(
        &mut wire_svc,
        b"med-wire2-s1",
        b"med-wire2-r1",
        b"media-limit",
        b"max 1 images",
        &(sent(3, 0, 0, 0), 12),
    );
    let (bounded, (counts, bytes)) =
        wire::bound_history(&wire_svc, b"med-wire2-s1", b"med-wire2-r1", &h);
    let mut summary = format!("ok={} ", ok).into_bytes();
    summary.extend_from_slice(&hist_s(&bounded));
    summary.extend_from_slice(
        format!(" counts i={} bytes={}", counts.image, bytes).as_bytes(),
    );
    p("med_wire_cap_bites", &summary);
    let ok = wire::record_failure(
        &mut wire_svc,
        b"med-wire2-s2",
        b"med-wire2-r2",
        b"payload-too-large",
        b"big",
        &(sent(3, 0, 0, 0), 9),
    );
    let (bounded, (counts, bytes)) =
        wire::bound_history(&wire_svc, b"med-wire2-s2", b"med-wire2-r2", &h);
    let mut summary = format!("ok={} ", ok).into_bytes();
    summary.extend_from_slice(&hist_s(&bounded));
    summary.extend_from_slice(
        format!(" counts i={} bytes={}", counts.image, bytes).as_bytes(),
    );
    p("med_wire_payload_bites", &summary);
'''

oracle_inc = """(* media_limit + Mime.essence + media_limit_wire: scenario
   fragment, assumes hex/p/po/pj. Output lines prefixed med_.
   Generated by gen_media_inc.py; do not hand-edit the tables. *)
let med_run () =
  let module ML = Media_limit in
  let module W = Media_limit_wire in
""" + oracle_tables + oracle_body + "\n"

rattle_inc = """// media_limit + mime::essence + media_limit_wire: scenario
// fragment, assumes hex/p/po/pj and crate::mime /
// crate::media_limit / crate::media_limit_wire /
// crate::message / crate::message_value / crate::json modules
// declared (message itself needs message_value). Output lines
// prefixed med_, mirroring oracle_media.inc. Generated by
// gen_media_inc.py; do not hand-edit the tables.
pub fn run_media() {
""" + rattle_tables + rattle_body + "}\n"

(here / "oracle_media.inc").write_text(oracle_inc)
(here / "rattle_media.inc").write_text(rattle_inc)
print("oracle_media.inc", len(oracle_inc), "rattle_media.inc", len(rattle_inc))
