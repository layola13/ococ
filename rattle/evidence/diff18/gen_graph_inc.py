#!/usr/bin/env python3
"""Generate slice18 graphemes probe + differential fragments from one
corpus table, so probe_graphemes.ml, oracle_graph.inc and
rattle_graph.inc run the same cases in the same order.

Corpus: grapheme-cluster cases (empty/ASCII/CR/LF/control, Extend,
SpacingMark, Prepend, ZWJ+Extended_Pictographic, regional
indicators, Hangul jamo, Indic virama, keycap, variation
selectors, skin-tone modifiers, invalid bytes), decode cases
(overlong/surrogate/truncated/lone-continuation/>U+10FFFF) and
truncated_tail cases. The fragments additionally emit, table-driven
from the range tables themselves, every range boundary point
(lo-1/lo/hi/hi+1, deduped) with classification bits and grapheme
context counts, plus an exhaustive digest over cp 0..0x2FFFF
(classification + four grapheme contexts, per 0x1000 block).
"""
import pathlib

HERE = pathlib.Path(__file__).resolve().parent


def u(*cps):
    return b"".join(chr(cp).encode("utf-8", "surrogatepass") for cp in cps)


ZWJ = 0x200D
RI = 0x1F1E6
PIC = 0x1F525  # fire, extended pictographic

CORPUS = [
    ("empty", b""),
    ("ascii", b"hello"),
    ("crlf", b"a\r\nb"),
    ("cr", b"a\rb"),
    ("lf", b"a\nb"),
    ("crcrlf", b"\r\r\n"),
    ("lfcr", b"\n\r"),
    ("crlfcrlf", b"\r\n\r\n"),
    ("controls", u(0x00, 0x01, 0x1F, 0x7F, 0x9F, 0x61)),
    ("tab", b"a\tb"),
    ("control_extend", u(0x01, 0x0301, 0x61)),
    ("cr_extend", u(0x0D, 0x0301)),
    ("lf_zwj", u(0x0A, ZWJ, 0x61)),
    ("combining", u(0x65, 0x0301, 0x0327, 0x62)),
    ("leading_combining", u(0x0301, 0x0327, 0x61)),
    ("spacing_mark", u(0x0915, 0x093E, 0x0915)),
    ("spacing_visarga", u(0x0915, 0x0903)),
    ("spacing_leading", u(0x093E, 0x61)),
    ("prepend", u(0x0600, 0x61, 0x62)),
    ("prepend2", u(0x0600, 0x0600, 0x61)),
    ("prepend_mid", u(0x61, 0x0600, 0x62)),
    ("prepend_control", u(0x0600, 0x01, 0x61)),
    ("prepend_extend", u(0x0600, 0x0301, 0x61)),
    ("zwj_family", u(0x1F468, ZWJ, 0x1F469, ZWJ, 0x1F467)),
    ("zwj_vs16", u(0x2764, 0xFE0F, ZWJ, PIC)),
    ("zwj_extend_chain", u(PIC, 0x0301, 0x0327, ZWJ, PIC)),
    ("zwj_spacing_before", u(PIC, 0x093E, ZWJ, PIC)),
    ("zwj_nonpicto_after", u(PIC, ZWJ, 0x61)),
    ("zwj_nonpicto_before", u(0x61, ZWJ, PIC)),
    ("zwj_alone", u(ZWJ)),
    ("zwj_leading_picto", u(ZWJ, PIC)),
    ("zwj_double", u(PIC, ZWJ, ZWJ, PIC)),
    ("zwj_plain", u(0x61, ZWJ, 0x62)),
    ("zwj_copyright", u(0x00A9, ZWJ, PIC)),
    ("ri1", u(RI)),
    ("ri2", u(RI, RI + 1)),
    ("ri3", u(RI, RI + 1, RI + 2)),
    ("ri4", u(RI, RI + 1, RI + 2, RI + 3)),
    ("ri5", u(RI, RI + 1, RI + 2, RI + 3, RI + 4)),
    ("ri_extend_ri", u(RI, 0x0301, RI + 1, RI + 2)),
    ("ri_zwj_ri", u(RI, ZWJ, RI + 1)),
    ("ri_mid", u(0x61, RI, RI + 1, RI + 2, 0x62)),
    ("jamo_ll", u(0x1100, 0x1101)),
    ("jamo_lv", u(0x1100, 0x1161)),
    ("jamo_l_lv", u(0x1100, 0xAC00)),
    ("jamo_l_lvt", u(0x1100, 0xAC01)),
    ("jamo_lv_v", u(0xAC00, 0x1161)),
    ("jamo_lv_t11a8", u(0xAC00, 0x11A8)),
    ("jamo_lv_td7fb", u(0xAC00, 0xD7FB)),
    ("jamo_lvt_t", u(0xAC01, 0xD7FB)),
    ("jamo_vv", u(0x1161, 0x1162)),
    ("jamo_vt", u(0x1161, 0xD7FB)),
    ("jamo_tt", u(0xD7FB, 0xD7FC)),
    ("jamo_lt", u(0x1100, 0xD7FB)),
    ("jamo_lv_l", u(0xAC00, 0x1100)),
    ("jamo_ext_l", u(0xA960, 0x1161)),
    ("jamo_ext_v", u(0x1100, 0xD7B0)),
    ("jamo_full", u(0x1100, 0x1161, 0x11A8)),
    ("jamo_syllable_end", u(0xD7A3, 0xD7FB)),
    ("virama_indic", u(0x0915, 0x094D, 0x0937)),
    ("virama_extend_cons", u(0x0915, 0x094D, 0x0301, 0x0937)),
    ("virama_extend2_cons", u(0x0915, 0x094D, 0x0301, 0x0327, 0x0937)),
    ("virama_plain", u(0x61, 0x094D, 0x62)),
    ("virama_leading", u(0x094D, 0x61)),
    ("virama_space", u(0x61, 0x094D, 0x20, 0x62)),
    ("virama_control", u(0x0915, 0x094D, 0x01)),
    ("virama_zwj_cons", u(0x0915, 0x094D, ZWJ, 0x0937)),
    ("virama_prepend111c0", u(0x111C0, 0x61)),
    ("keycap", u(0x31, 0xFE0F, 0x20E3)),
    ("keycap_no_vs", u(0x23, 0x20E3)),
    ("keycap_letter", u(0x61, 0x20E3)),
    ("vs16", u(0x2764, 0xFE0F)),
    ("vs_bmp", u(0x61, 0xFE00)),
    ("vs_supplement", u(0x61, 0xE0100)),
    ("skin_tone", u(0x1F44D, 0x1F3FD)),
    ("skin_tone_letter", u(0x61, 0x1F3FB)),
    ("skin_tone_alone", u(0x1F3FB, 0x61)),
    ("skin_tone_zwj", u(0x1F44D, 0x1F3FD, ZWJ, PIC)),
    ("invalid_ff", b"\xff"),
    ("invalid_mid", b"a\xffb"),
    ("invalid_pair", b"\xff\xfe"),
    ("invalid_c3_28", b"\xc3\x28"),
    ("overlong_c0", b"\xc0\x80"),
    ("overlong_c1", b"\xc1\xbf"),
    ("overlong_e0", b"\xe0\x80\x80"),
    ("overlong_e0_9f", b"\xe0\x9f\xbf"),
    ("surrogate_hi", b"\xed\xa0\x80"),
    ("surrogate_lo", b"\xed\xbf\xbf"),
    ("above_max", b"\xf4\x90\x80\x80"),
    ("lead_f5", b"\xf5\x80\x80\x80"),
    ("trunc_c3", b"a\xc3"),
    ("trunc_e2", b"\xe2\x82"),
    ("trunc_f0", b"\xf0\x9f\x91"),
    ("lone_cont", b"\x80\x80a"),
    ("invalid_extend", b"\xff" + u(0x0301)),
    ("extend_invalid", u(0x0301) + b"\xff"),
    ("invalid_zwj_picto", b"\xff" + u(ZWJ, PIC)),
    ("picto_zwj_invalid", u(PIC, ZWJ) + b"\xff"),
    ("fffd_extend", u(0xFFFD, 0x0301)),
    ("c1_control", b"\xc2\x80a"),
    ("nbsp", u(0x61, 0x00A0, 0x62)),
    ("bom", u(0xFEFF, 0x61)),
    ("zwsp", u(0x61, 0x200B, 0x62)),
    ("soft_hyphen", u(0x61, 0x00AD, 0x62)),
    ("mixed", u(0x61, 0x0301) + b"\r\n" + u(RI, RI + 1, PIC, ZWJ, PIC) + b"\xffz"),
]

DECODE_CASES = [
    b"", b"a", b"\x7f", b"\xc2\x80", b"\xdf\xbf", b"\xe0\xa0\x80",
    b"\xed\x9f\xbf", b"\xee\x80\x80", b"\xef\xbf\xbf", b"\xf0\x90\x80\x80",
    b"\xf4\x8f\xbf\xbf", b"\xc0\x80", b"\xc1\xbf", b"\xc2", b"\xc2A",
    b"\xe0\x80\x80", b"\xe0\x9f\xbf", b"\xe1\x80", b"\xe1\x80A",
    b"\xed\xa0\x80", b"\xed\xbf\xbf", b"\xf0\x80\x80\x80",
    b"\xf0\x8f\xbf\xbf", b"\xf1\x80\x80", b"\xf1\x80\x80A",
    b"\xf4\x90\x80\x80", b"\xf5\x80\x80\x80", b"\x80", b"\xbf",
    b"\xfe", b"\xff", b"a\xc3\xa9b", b"\xe2\x82\xac",
]

TRUNC_CASES = [
    b"", b"a", b"\xc3", b"\xc3\xa9", b"a\xc3", b"\xe2", b"\xe2\x82",
    b"\xe2\x82\xac", b"\xe0\xa0", b"\xe0\x80", b"\xed\x9f", b"\xed\xa0",
    b"\xf0", b"\xf0\x9f", b"\xf0\x9f\x91", b"\xf0\x90", b"\xf0\x80",
    b"\xf4\x8f", b"\xf4\x90", b"\xf5", b"\x80", b"\xc0", b"\xc1",
    b"\xe2A", b"ab\xe2\x82", b"\xc2\x80", b"\xf4\x8f\xbf",
]

# Extra boundary points beyond the four range tables: control and
# jamo edges, CR/LF/ZWJ/RI/skin-tone edges, every virama, extremes.
EXTRA_POINTS = [
    0x00, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x1F, 0x20, 0x7E,
    0x7F, 0x9F, 0xA0, 0xAC, 0xAD, 0xAE, 0x61B, 0x61C, 0x61D, 0x180D,
    0x180E, 0x180F, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x2010,
    0x2029, 0x202A, 0x202E, 0x202F, 0x205F, 0x2060, 0x2064, 0x2065,
    0x2066, 0x206F, 0x2070, 0xFEFE, 0xFEFF, 0xFF00, 0xFFEF, 0xFFF0,
    0xFFFB, 0xFFFC, 0xFFFD, 0x1100, 0x115F, 0x1160, 0x11A7, 0x11A8,
    0x11FF, 0x1200, 0xA960, 0xA97C, 0xA97D, 0xAC00, 0xAC01, 0xD7A3,
    0xD7A4, 0xD7B0, 0xD7C6, 0xD7C7, 0xD7FB, 0xD7FF, 0xD800,
    0x1F1E5, 0x1F1E6, 0x1F1FF, 0x1F200, 0x1F3FA, 0x1F3FB, 0x1F3FF,
    0x1F400, 0x10FFFF, 0x110000,
    0x94D, 0x9CD, 0xA4D, 0xACD, 0xB4D, 0xBCD, 0xC4D, 0xCCD, 0xD4D,
    0xDCA, 0x1039, 0x17D1, 0x17D3, 0x1B45, 0xA98B, 0xA9C0, 0xAAF6,
    0xEB9, 0xEBA, 0x110B9, 0x11133, 0x111C0, 0x11241, 0x11722,
    0x11A47, 0x11C3F, 0x16AF5,
]


def ocaml_str(b):
    return '"' + "".join(f"\\x{c:02x}" for c in b) + '"'


def rattle_str(b):
    return 'b"' + "".join(f"\\x{c:02x}" for c in b) + '"'


def ocaml_list(items, fmt):
    return "[ " + "; ".join(fmt(x) for x in items) + " ]"


# ---------------------------------------------------------------- OCaml

OCAML_BODY = r'''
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
'''

RATTLE_BODY = r'''
    fn gra_show(label: &str, s: &[u8]) {
        let gs = tu::graphemes(s);
        let mut out = format!("{}:", gs.len());
        for (i, g) in gs.iter().enumerate() {
            if i > 0 {
                out.push('.');
            }
            out.push_str(&hex(g));
        }
        p(label, out.as_bytes());
    }
    for (label, s) in gra_corpus.iter() {
        gra_show(&format!("gra_{}", label), s);
    }
    for (idx, s) in gra_decode_cases.iter().enumerate() {
        let mut parts: Vec<String> = Vec::new();
        for i in 0..s.len() {
            let (cp, step) = tu::decode(s, i);
            parts.push(format!("{:x}/{}", cp, step));
        }
        p(&format!("gra_dec{:02}", idx), parts.join(",").as_bytes());
        let cps: Vec<String> = tu::codepoints(s)
            .iter()
            .map(|(cp, text)| format!("{:x}:{}", cp, hex(text)))
            .collect();
        p(&format!("gra_cp{:02}", idx), cps.join(",").as_bytes());
    }
    for (idx, s) in gra_trunc_cases.iter().enumerate() {
        let mut out = String::new();
        for i in 0..s.len() {
            out.push(if tu::truncated_tail(s, i) { '1' } else { '0' });
        }
        p(&format!("gra_tt{:02}", idx), out.as_bytes());
    }
    fn gra_enc(cp: i64) -> Vec<u8> {
        let mut b: Vec<u8> = Vec::new();
        if cp < 0x80 {
            b.push(cp as u8);
        } else if cp < 0x800 {
            b.push((0xC0 | (cp >> 6)) as u8);
            b.push((0x80 | (cp & 0x3F)) as u8);
        } else if cp < 0x10000 {
            b.push((0xE0 | (cp >> 12)) as u8);
            b.push((0x80 | ((cp >> 6) & 0x3F)) as u8);
            b.push((0x80 | (cp & 0x3F)) as u8);
        } else {
            b.push((0xF0 | (cp >> 18)) as u8);
            b.push((0x80 | ((cp >> 12) & 0x3F)) as u8);
            b.push((0x80 | ((cp >> 6) & 0x3F)) as u8);
            b.push((0x80 | (cp & 0x3F)) as u8);
        }
        b
    }
    fn gra_bits(cp: i64) -> i64 {
        (if tu::is_extend(cp) { 1 } else { 0 })
            | (if tu::is_spacing_mark(cp) { 2 } else { 0 })
            | (if tu::is_prepend(cp) { 4 } else { 0 })
            | (if tu::is_extended_pictographic(cp) { 8 } else { 0 })
            | (if tu::is_control(cp) { 16 } else { 0 })
            | (if tu::is_virama(cp) { 32 } else { 0 })
    }
    fn gra_jamo(cp: i64) -> i64 {
        match tu::jamo_class(cp) {
            tu::Jamo::L => 0,
            tu::Jamo::V => 1,
            tu::Jamo::T => 2,
            tu::Jamo::LV => 3,
            tu::Jamo::LVT => 4,
            tu::Jamo::Other => 5,
        }
    }
    fn gra_ctx(cp: i64) -> (i64, i64, i64, i64, i64) {
        let e = gra_enc(cp);
        let cat = |parts: &[&[u8]]| -> Vec<u8> {
            let mut v: Vec<u8> = Vec::new();
            for part in parts {
                v.extend_from_slice(part);
            }
            v
        };
        let n = |s: &[u8]| tu::graphemes(s).len() as i64;
        (
            n(&cat(&[b"a", &e])),
            n(&cat(&[&e, b"a"])),
            n(&cat(&[&gra_enc(0x1F525), &gra_enc(0x200D), &e])),
            n(&cat(&[&e, &gra_enc(0x0301)])),
            n(&cat(&[&e, &gra_enc(0x200D), &gra_enc(0x1F525)])),
        )
    }
    let mut gra_points: Vec<i64> = gra_extra_points.to_vec();
    for ranges in [
        crate::tui_util_tables::EXTEND_RANGES,
        crate::tui_util_tables::SPACING_MARK_RANGES,
        crate::tui_util_tables::PREPEND_RANGES,
        crate::tui_util_tables::EXTENDED_PICTOGRAPHIC_RANGES,
    ] {
        for (lo, hi) in ranges {
            gra_points.push(lo - 1);
            gra_points.push(*lo);
            gra_points.push(*hi);
            gra_points.push(hi + 1);
        }
    }
    gra_points.retain(|cp| *cp >= 0);
    gra_points.sort();
    gra_points.dedup();
    for cp in gra_points.iter() {
        let (c1, c2, c3, c4, c5) = gra_ctx(*cp);
        p(
            &format!("gra_b_{:x}", cp),
            format!(
                "{},{},{},{},{},{},{}",
                gra_bits(*cp),
                gra_jamo(*cp),
                c1,
                c2,
                c3,
                c4,
                c5
            )
            .as_bytes(),
        );
    }
    for block in 0..=0x2Fi64 {
        let mut h: i64 = 0;
        for cp in (block * 0x1000)..=(block * 0x1000 + 0xFFF) {
            let (c1, c2, c3, c4, _) = gra_ctx(cp);
            let v = gra_bits(cp)
                | (gra_jamo(cp) << 6)
                | (c1 << 9)
                | (c2 << 11)
                | (c3 << 13)
                | (c4 << 15);
            h = (h * 131 + v + 1) % 1000000007;
        }
        p(&format!("gra_x_{:02x}", block), format!("{}", h).as_bytes());
    }
'''


def ocaml_tables():
    corpus = ocaml_list(CORPUS, lambda kv: f'("{kv[0]}", {ocaml_str(kv[1])})')
    dec = ocaml_list(DECODE_CASES, ocaml_str)
    trunc = ocaml_list(TRUNC_CASES, ocaml_str)
    extra = ocaml_list(EXTRA_POINTS, lambda cp: f"0x{cp:X}")
    return (
        f"  let gra_corpus = {corpus} in\n"
        f"  let gra_decode_cases = {dec} in\n"
        f"  let gra_trunc_cases = {trunc} in\n"
        f"  let gra_extra_points = {extra} in\n"
    )


def rattle_tables():
    corpus = ",\n        ".join(
        f'("{label}", {rattle_str(b)}.as_slice())' for label, b in CORPUS
    )
    dec = ", ".join(f"{rattle_str(b)}.as_slice()" for b in DECODE_CASES)
    trunc = ", ".join(f"{rattle_str(b)}.as_slice()" for b in TRUNC_CASES)
    extra = ", ".join(f"0x{cp:X}" for cp in EXTRA_POINTS)
    return (
        f"    let gra_corpus: &[(&str, &[u8])] = &[\n        {corpus},\n    ];\n"
        f"    let gra_decode_cases: &[&[u8]] = &[{dec}];\n"
        f"    let gra_trunc_cases: &[&[u8]] = &[{trunc}];\n"
        f"    let gra_extra_points: &[i64] = &[{extra}];\n"
    )


oracle_inc = (
    "(* tui_util graphemes: scenario fragment, assumes hex/p/po/pj\n"
    "   helpers and the Tui_util module (diff18/tui_util.ml, graphemes\n"
    "   dependency subset verbatim from the oracle). Output lines\n"
    "   prefixed gra_, mirroring rattle_graph.inc. Generated by\n"
    "   diff18/gen_graph_inc.py; do not hand-edit the tables. *)\n"
    "let gra_run () =\n" + ocaml_tables() + OCAML_BODY
)

rattle_inc = (
    "// tui_util graphemes: scenario fragment, assumes hex/p/po/pj\n"
    "// helpers and crate::tui_util / crate::tui_util_tables modules\n"
    "// declared. Output lines prefixed gra_, mirroring\n"
    "// oracle_graph.inc. Generated by diff18/gen_graph_inc.py; do\n"
    "// not hand-edit the tables.\n"
    "pub fn run_graph() {\n"
    "    use crate::tui_util as tu;\n" + rattle_tables() + RATTLE_BODY + "}\n"
)

probe = (
    "(* Probe: pin Tui_util graphemes-subset semantics on the frozen\n"
    "   oracle subset (diff18/tui_util.ml, verbatim extraction)\n"
    "   before the Rattle port. Same corpus/order as the gra_\n"
    "   differential fragments (gen_graph_inc.py), plus exception\n"
    "   shapes at out-of-range offsets. *)\n"
    "let hex s =\n"
    "  let b = Buffer.create 16 in\n"
    "  String.iter (fun c -> Printf.bprintf b \"%02x\" (Char.code c)) s;\n"
    "  Buffer.contents b\n\n"
    "let p label s = Printf.printf \"%s %s\\n\" label (hex s)\n"
    "let po label = function\n"
    "  | None -> Printf.printf \"%s None\\n\" label\n"
    "  | Some s -> p label s\n"
    "let pj _label _j = ()\n\n"
    "let gra_run () =\n" + ocaml_tables() + OCAML_BODY + "\n"
    "let () =\n"
    "  gra_run ();\n"
    "  let show_exn label f =\n"
    "    p label\n"
    "      (try f (); \"no-exn\" with e -> Printexc.to_string e)\n"
    "  in\n"
    "  show_exn \"probe_decode_at_len\" (fun () ->\n"
    "      ignore (Tui_util.decode \"a\" 1));\n"
    "  show_exn \"probe_decode_empty\" (fun () ->\n"
    "      ignore (Tui_util.decode \"\" 0));\n"
    "  show_exn \"probe_decode_negative\" (fun () ->\n"
    "      ignore (Tui_util.decode \"a\" (-1)));\n"
    "  show_exn \"probe_trunc_at_len\" (fun () ->\n"
    "      ignore (Tui_util.truncated_tail \"a\" 1));\n"
    "  show_exn \"probe_trunc_empty\" (fun () ->\n"
    "      ignore (Tui_util.truncated_tail \"\" 0));\n"
    "  p \"probe_is_extend_skin\"\n"
    "    (String.concat \",\"\n"
    "       (List.map\n"
    "          (fun cp ->\n"
    "            Printf.sprintf \"%x:%b\" cp (Tui_util.is_extend cp))\n"
    "          [ 0x1F3FA; 0x1F3FB; 0x1F3FD; 0x1F3FF; 0x1F400 ]));\n"
    "  p \"probe_jamo_11a8_11ff\"\n"
    "    (String.concat \",\"\n"
    "       (List.map\n"
    "          (fun cp ->\n"
    "            Printf.sprintf \"%x:%s\" cp\n"
    "              (match Tui_util.jamo_class cp with\n"
    "              | Tui_util.L -> \"L\"\n"
    "              | Tui_util.V -> \"V\"\n"
    "              | Tui_util.T -> \"T\"\n"
    "              | Tui_util.LV -> \"LV\"\n"
    "              | Tui_util.LVT -> \"LVT\"\n"
    "              | Tui_util.Other -> \"Other\"))\n"
    "          [ 0x1160; 0x11A7; 0x11A8; 0x11FF; 0xD7FB ]))\n"
)

(HERE / "oracle_graph.inc").write_text(oracle_inc)
(HERE / "rattle_graph.inc").write_text(rattle_inc)
(HERE / "probe_graphemes.ml").write_text(probe)
print(f"corpus={len(CORPUS)} decode={len(DECODE_CASES)} trunc={len(TRUNC_CASES)} extra={len(EXTRA_POINTS)}")
