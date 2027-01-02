(* Probe: pin Tui_util graphemes-subset semantics on the frozen
   oracle subset (diff18/tui_util.ml, verbatim extraction)
   before the Rattle port. Same corpus/order as the gra_
   differential fragments (gen_graph_inc.py), plus exception
   shapes at out-of-range offsets. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)
let po label = function
  | None -> Printf.printf "%s None\n" label
  | Some s -> p label s
let pj _label _j = ()

let gra_run () =
  let gra_corpus = [ ("empty", ""); ("ascii", "\x68\x65\x6c\x6c\x6f"); ("crlf", "\x61\x0d\x0a\x62"); ("cr", "\x61\x0d\x62"); ("lf", "\x61\x0a\x62"); ("crcrlf", "\x0d\x0d\x0a"); ("lfcr", "\x0a\x0d"); ("crlfcrlf", "\x0d\x0a\x0d\x0a"); ("controls", "\x00\x01\x1f\x7f\xc2\x9f\x61"); ("tab", "\x61\x09\x62"); ("control_extend", "\x01\xcc\x81\x61"); ("cr_extend", "\x0d\xcc\x81"); ("lf_zwj", "\x0a\xe2\x80\x8d\x61"); ("combining", "\x65\xcc\x81\xcc\xa7\x62"); ("leading_combining", "\xcc\x81\xcc\xa7\x61"); ("spacing_mark", "\xe0\xa4\x95\xe0\xa4\xbe\xe0\xa4\x95"); ("spacing_visarga", "\xe0\xa4\x95\xe0\xa4\x83"); ("spacing_leading", "\xe0\xa4\xbe\x61"); ("prepend", "\xd8\x80\x61\x62"); ("prepend2", "\xd8\x80\xd8\x80\x61"); ("prepend_mid", "\x61\xd8\x80\x62"); ("prepend_control", "\xd8\x80\x01\x61"); ("prepend_extend", "\xd8\x80\xcc\x81\x61"); ("zwj_family", "\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9\xe2\x80\x8d\xf0\x9f\x91\xa7"); ("zwj_vs16", "\xe2\x9d\xa4\xef\xb8\x8f\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("zwj_extend_chain", "\xf0\x9f\x94\xa5\xcc\x81\xcc\xa7\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("zwj_spacing_before", "\xf0\x9f\x94\xa5\xe0\xa4\xbe\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("zwj_nonpicto_after", "\xf0\x9f\x94\xa5\xe2\x80\x8d\x61"); ("zwj_nonpicto_before", "\x61\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("zwj_alone", "\xe2\x80\x8d"); ("zwj_leading_picto", "\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("zwj_double", "\xf0\x9f\x94\xa5\xe2\x80\x8d\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("zwj_plain", "\x61\xe2\x80\x8d\x62"); ("zwj_copyright", "\xc2\xa9\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("ri1", "\xf0\x9f\x87\xa6"); ("ri2", "\xf0\x9f\x87\xa6\xf0\x9f\x87\xa7"); ("ri3", "\xf0\x9f\x87\xa6\xf0\x9f\x87\xa7\xf0\x9f\x87\xa8"); ("ri4", "\xf0\x9f\x87\xa6\xf0\x9f\x87\xa7\xf0\x9f\x87\xa8\xf0\x9f\x87\xa9"); ("ri5", "\xf0\x9f\x87\xa6\xf0\x9f\x87\xa7\xf0\x9f\x87\xa8\xf0\x9f\x87\xa9\xf0\x9f\x87\xaa"); ("ri_extend_ri", "\xf0\x9f\x87\xa6\xcc\x81\xf0\x9f\x87\xa7\xf0\x9f\x87\xa8"); ("ri_zwj_ri", "\xf0\x9f\x87\xa6\xe2\x80\x8d\xf0\x9f\x87\xa7"); ("ri_mid", "\x61\xf0\x9f\x87\xa6\xf0\x9f\x87\xa7\xf0\x9f\x87\xa8\x62"); ("jamo_ll", "\xe1\x84\x80\xe1\x84\x81"); ("jamo_lv", "\xe1\x84\x80\xe1\x85\xa1"); ("jamo_l_lv", "\xe1\x84\x80\xea\xb0\x80"); ("jamo_l_lvt", "\xe1\x84\x80\xea\xb0\x81"); ("jamo_lv_v", "\xea\xb0\x80\xe1\x85\xa1"); ("jamo_lv_t11a8", "\xea\xb0\x80\xe1\x86\xa8"); ("jamo_lv_td7fb", "\xea\xb0\x80\xed\x9f\xbb"); ("jamo_lvt_t", "\xea\xb0\x81\xed\x9f\xbb"); ("jamo_vv", "\xe1\x85\xa1\xe1\x85\xa2"); ("jamo_vt", "\xe1\x85\xa1\xed\x9f\xbb"); ("jamo_tt", "\xed\x9f\xbb\xed\x9f\xbc"); ("jamo_lt", "\xe1\x84\x80\xed\x9f\xbb"); ("jamo_lv_l", "\xea\xb0\x80\xe1\x84\x80"); ("jamo_ext_l", "\xea\xa5\xa0\xe1\x85\xa1"); ("jamo_ext_v", "\xe1\x84\x80\xed\x9e\xb0"); ("jamo_full", "\xe1\x84\x80\xe1\x85\xa1\xe1\x86\xa8"); ("jamo_syllable_end", "\xed\x9e\xa3\xed\x9f\xbb"); ("virama_indic", "\xe0\xa4\x95\xe0\xa5\x8d\xe0\xa4\xb7"); ("virama_extend_cons", "\xe0\xa4\x95\xe0\xa5\x8d\xcc\x81\xe0\xa4\xb7"); ("virama_extend2_cons", "\xe0\xa4\x95\xe0\xa5\x8d\xcc\x81\xcc\xa7\xe0\xa4\xb7"); ("virama_plain", "\x61\xe0\xa5\x8d\x62"); ("virama_leading", "\xe0\xa5\x8d\x61"); ("virama_space", "\x61\xe0\xa5\x8d\x20\x62"); ("virama_control", "\xe0\xa4\x95\xe0\xa5\x8d\x01"); ("virama_zwj_cons", "\xe0\xa4\x95\xe0\xa5\x8d\xe2\x80\x8d\xe0\xa4\xb7"); ("virama_prepend111c0", "\xf0\x91\x87\x80\x61"); ("keycap", "\x31\xef\xb8\x8f\xe2\x83\xa3"); ("keycap_no_vs", "\x23\xe2\x83\xa3"); ("keycap_letter", "\x61\xe2\x83\xa3"); ("vs16", "\xe2\x9d\xa4\xef\xb8\x8f"); ("vs_bmp", "\x61\xef\xb8\x80"); ("vs_supplement", "\x61\xf3\xa0\x84\x80"); ("skin_tone", "\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbd"); ("skin_tone_letter", "\x61\xf0\x9f\x8f\xbb"); ("skin_tone_alone", "\xf0\x9f\x8f\xbb\x61"); ("skin_tone_zwj", "\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbd\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("invalid_ff", "\xff"); ("invalid_mid", "\x61\xff\x62"); ("invalid_pair", "\xff\xfe"); ("invalid_c3_28", "\xc3\x28"); ("overlong_c0", "\xc0\x80"); ("overlong_c1", "\xc1\xbf"); ("overlong_e0", "\xe0\x80\x80"); ("overlong_e0_9f", "\xe0\x9f\xbf"); ("surrogate_hi", "\xed\xa0\x80"); ("surrogate_lo", "\xed\xbf\xbf"); ("above_max", "\xf4\x90\x80\x80"); ("lead_f5", "\xf5\x80\x80\x80"); ("trunc_c3", "\x61\xc3"); ("trunc_e2", "\xe2\x82"); ("trunc_f0", "\xf0\x9f\x91"); ("lone_cont", "\x80\x80\x61"); ("invalid_extend", "\xff\xcc\x81"); ("extend_invalid", "\xcc\x81\xff"); ("invalid_zwj_picto", "\xff\xe2\x80\x8d\xf0\x9f\x94\xa5"); ("picto_zwj_invalid", "\xf0\x9f\x94\xa5\xe2\x80\x8d\xff"); ("fffd_extend", "\xef\xbf\xbd\xcc\x81"); ("c1_control", "\xc2\x80\x61"); ("nbsp", "\x61\xc2\xa0\x62"); ("bom", "\xef\xbb\xbf\x61"); ("zwsp", "\x61\xe2\x80\x8b\x62"); ("soft_hyphen", "\x61\xc2\xad\x62"); ("mixed", "\x61\xcc\x81\x0d\x0a\xf0\x9f\x87\xa6\xf0\x9f\x87\xa7\xf0\x9f\x94\xa5\xe2\x80\x8d\xf0\x9f\x94\xa5\xff\x7a") ] in
  let gra_decode_cases = [ ""; "\x61"; "\x7f"; "\xc2\x80"; "\xdf\xbf"; "\xe0\xa0\x80"; "\xed\x9f\xbf"; "\xee\x80\x80"; "\xef\xbf\xbf"; "\xf0\x90\x80\x80"; "\xf4\x8f\xbf\xbf"; "\xc0\x80"; "\xc1\xbf"; "\xc2"; "\xc2\x41"; "\xe0\x80\x80"; "\xe0\x9f\xbf"; "\xe1\x80"; "\xe1\x80\x41"; "\xed\xa0\x80"; "\xed\xbf\xbf"; "\xf0\x80\x80\x80"; "\xf0\x8f\xbf\xbf"; "\xf1\x80\x80"; "\xf1\x80\x80\x41"; "\xf4\x90\x80\x80"; "\xf5\x80\x80\x80"; "\x80"; "\xbf"; "\xfe"; "\xff"; "\x61\xc3\xa9\x62"; "\xe2\x82\xac" ] in
  let gra_trunc_cases = [ ""; "\x61"; "\xc3"; "\xc3\xa9"; "\x61\xc3"; "\xe2"; "\xe2\x82"; "\xe2\x82\xac"; "\xe0\xa0"; "\xe0\x80"; "\xed\x9f"; "\xed\xa0"; "\xf0"; "\xf0\x9f"; "\xf0\x9f\x91"; "\xf0\x90"; "\xf0\x80"; "\xf4\x8f"; "\xf4\x90"; "\xf5"; "\x80"; "\xc0"; "\xc1"; "\xe2\x41"; "\x61\x62\xe2\x82"; "\xc2\x80"; "\xf4\x8f\xbf" ] in
  let gra_extra_points = [ 0x0; 0x8; 0x9; 0xA; 0xB; 0xC; 0xD; 0xE; 0x1F; 0x20; 0x7E; 0x7F; 0x9F; 0xA0; 0xAC; 0xAD; 0xAE; 0x61B; 0x61C; 0x61D; 0x180D; 0x180E; 0x180F; 0x200B; 0x200C; 0x200D; 0x200E; 0x200F; 0x2010; 0x2029; 0x202A; 0x202E; 0x202F; 0x205F; 0x2060; 0x2064; 0x2065; 0x2066; 0x206F; 0x2070; 0xFEFE; 0xFEFF; 0xFF00; 0xFFEF; 0xFFF0; 0xFFFB; 0xFFFC; 0xFFFD; 0x1100; 0x115F; 0x1160; 0x11A7; 0x11A8; 0x11FF; 0x1200; 0xA960; 0xA97C; 0xA97D; 0xAC00; 0xAC01; 0xD7A3; 0xD7A4; 0xD7B0; 0xD7C6; 0xD7C7; 0xD7FB; 0xD7FF; 0xD800; 0x1F1E5; 0x1F1E6; 0x1F1FF; 0x1F200; 0x1F3FA; 0x1F3FB; 0x1F3FF; 0x1F400; 0x10FFFF; 0x110000; 0x94D; 0x9CD; 0xA4D; 0xACD; 0xB4D; 0xBCD; 0xC4D; 0xCCD; 0xD4D; 0xDCA; 0x1039; 0x17D1; 0x17D3; 0x1B45; 0xA98B; 0xA9C0; 0xAAF6; 0xEB9; 0xEBA; 0x110B9; 0x11133; 0x111C0; 0x11241; 0x11722; 0x11A47; 0x11C3F; 0x16AF5 ] in

  let gra_hex s =
    let b = Buffer.create 16 in
    String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
    Buffer.contents b
  in
  let gra_show label s =
    let gs = Tui_util.graphemes s in
    p label
      (Printf.sprintf "%d:%s" (List.length gs)
         (String.concat "." (List.map gra_hex gs)))
  in
  List.iter (fun (label, s) -> gra_show ("gra_" ^ label) s) gra_corpus;
  List.iteri
    (fun idx s ->
      let parts = ref [] in
      for i = 0 to String.length s - 1 do
        let cp, step = Tui_util.decode s i in
        parts := Printf.sprintf "%x/%d" cp step :: !parts
      done;
      p
        (Printf.sprintf "gra_dec%02d" idx)
        (String.concat "," (List.rev !parts));
      let cps =
        List.map
          (fun (cp, text) -> Printf.sprintf "%x:%s" cp (gra_hex text))
          (Tui_util.codepoints s)
      in
      p (Printf.sprintf "gra_cp%02d" idx) (String.concat "," cps))
    gra_decode_cases;
  List.iteri
    (fun idx s ->
      let parts = ref [] in
      for i = 0 to String.length s - 1 do
        parts :=
          (if Tui_util.truncated_tail s i then "1" else "0") :: !parts
      done;
      p
        (Printf.sprintf "gra_tt%02d" idx)
        (String.concat "" (List.rev !parts)))
    gra_trunc_cases;
  let gra_enc cp =
    let b = Buffer.create 4 in
    if cp < 0x80 then Buffer.add_char b (Char.chr cp)
    else if cp < 0x800 then begin
      Buffer.add_char b (Char.chr (0xC0 lor (cp lsr 6)));
      Buffer.add_char b (Char.chr (0x80 lor (cp land 0x3F)))
    end
    else if cp < 0x10000 then begin
      Buffer.add_char b (Char.chr (0xE0 lor (cp lsr 12)));
      Buffer.add_char b (Char.chr (0x80 lor ((cp lsr 6) land 0x3F)));
      Buffer.add_char b (Char.chr (0x80 lor (cp land 0x3F)))
    end
    else begin
      Buffer.add_char b (Char.chr (0xF0 lor (cp lsr 18)));
      Buffer.add_char b (Char.chr (0x80 lor ((cp lsr 12) land 0x3F)));
      Buffer.add_char b (Char.chr (0x80 lor ((cp lsr 6) land 0x3F)));
      Buffer.add_char b (Char.chr (0x80 lor (cp land 0x3F)))
    end;
    Buffer.contents b
  in
  let gra_bits cp =
    (if Tui_util.is_extend cp then 1 else 0)
    lor (if Tui_util.is_spacing_mark cp then 2 else 0)
    lor (if Tui_util.is_prepend cp then 4 else 0)
    lor (if Tui_util.is_extended_pictographic cp then 8 else 0)
    lor (if Tui_util.is_control cp then 16 else 0)
    lor (if Tui_util.is_virama cp then 32 else 0)
  in
  let gra_jamo cp =
    match Tui_util.jamo_class cp with
    | Tui_util.L -> 0
    | Tui_util.V -> 1
    | Tui_util.T -> 2
    | Tui_util.LV -> 3
    | Tui_util.LVT -> 4
    | Tui_util.Other -> 5
  in
  let gra_ctx cp =
    let e = gra_enc cp in
    let n s = List.length (Tui_util.graphemes s) in
    ( n ("a" ^ e),
      n (e ^ "a"),
      n (gra_enc 0x1F525 ^ gra_enc 0x200D ^ e),
      n (e ^ gra_enc 0x0301),
      n (e ^ gra_enc 0x200D ^ gra_enc 0x1F525) )
  in
  let gra_points = ref gra_extra_points in
  let gra_add_ranges ranges =
    Array.iter
      (fun (lo, hi) ->
        gra_points := (lo - 1) :: lo :: hi :: (hi + 1) :: !gra_points)
      ranges
  in
  gra_add_ranges Tui_util.extend_ranges;
  gra_add_ranges Tui_util.spacing_mark_ranges;
  gra_add_ranges Tui_util.prepend_ranges;
  gra_add_ranges Tui_util.extended_pictographic_ranges;
  let gra_points =
    List.sort_uniq compare (List.filter (fun cp -> cp >= 0) !gra_points)
  in
  List.iter
    (fun cp ->
      let c1, c2, c3, c4, c5 = gra_ctx cp in
      p
        (Printf.sprintf "gra_b_%x" cp)
        (Printf.sprintf "%d,%d,%d,%d,%d,%d,%d" (gra_bits cp)
           (gra_jamo cp) c1 c2 c3 c4 c5))
    gra_points;
  for block = 0 to 0x2F do
    let h = ref 0 in
    for cp = block * 0x1000 to (block * 0x1000) + 0xFFF do
      let c1, c2, c3, c4, _ = gra_ctx cp in
      let v =
        gra_bits cp lor (gra_jamo cp lsl 6) lor (c1 lsl 9)
        lor (c2 lsl 11) lor (c3 lsl 13) lor (c4 lsl 15)
      in
      h := ((!h * 131) + v + 1) mod 1000000007
    done;
    p (Printf.sprintf "gra_x_%02x" block) (string_of_int !h)
  done

let () =
  gra_run ();
  let show_exn label f =
    p label
      (try f (); "no-exn" with e -> Printexc.to_string e)
  in
  show_exn "probe_decode_at_len" (fun () ->
      ignore (Tui_util.decode "a" 1));
  show_exn "probe_decode_empty" (fun () ->
      ignore (Tui_util.decode "" 0));
  show_exn "probe_decode_negative" (fun () ->
      ignore (Tui_util.decode "a" (-1)));
  show_exn "probe_trunc_at_len" (fun () ->
      ignore (Tui_util.truncated_tail "a" 1));
  show_exn "probe_trunc_empty" (fun () ->
      ignore (Tui_util.truncated_tail "" 0));
  p "probe_is_extend_skin"
    (String.concat ","
       (List.map
          (fun cp ->
            Printf.sprintf "%x:%b" cp (Tui_util.is_extend cp))
          [ 0x1F3FA; 0x1F3FB; 0x1F3FD; 0x1F3FF; 0x1F400 ]));
  p "probe_jamo_11a8_11ff"
    (String.concat ","
       (List.map
          (fun cp ->
            Printf.sprintf "%x:%s" cp
              (match Tui_util.jamo_class cp with
              | Tui_util.L -> "L"
              | Tui_util.V -> "V"
              | Tui_util.T -> "T"
              | Tui_util.LV -> "LV"
              | Tui_util.LVT -> "LVT"
              | Tui_util.Other -> "Other"))
          [ 0x1160; 0x11A7; 0x11A8; 0x11FF; 0xD7FB ]))
