#!/usr/bin/env python3
"""Generate slice30 qr differential inc pair from one case table.

Oracle side: slice30_qr_oracle.inc (let slice30_qr_run ()).
Rattle side: slice30_qr_rattle.inc (fn slice30_qr_run()).
Also emits oracle_main30_qr.ml (inc + call) and
driver30_qr.rt (pub mod qr; + inc + main).
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
MAXI = 4611686018427387903
MINI = -4611686018427387904

# capacity / max bytes per version, from probe_qr.out
MAXBYTES = [17,32,53,78,106,134,154,192,230,271,321,367,425,458,520,586,
            644,718,792,858,929,1003,1091,1171,1273,1367,1465,1528,1628,
            1732,1840,1952,2068,2188,2303,2431,2563,2699,2809,2953]

oracle = []
rattle = []

def both(o, r):
    oracle.append(o)
    rattle.append(r)

def lit(b):
    """bytes -> escaped literal body shared by OCaml and Rust byte str."""
    out = []
    for c in b:
        if 32 <= c < 127 and chr(c) not in '"\\':
            out.append(chr(c))
        else:
            out.append("\\x%02x" % c)
    return "".join(out)

def o_str(b): return '"%s"' % lit(b)
def r_str(b): return 'b"%s"' % lit(b)

# ---- case emitters -------------------------------------------------

def case_tables():
    both('s30_p "ecc" (s30_ints (Array.to_list Q.ecc_per_block));',
         's30_p("ecc", &s30_ints(&qr::ECC_PER_BLOCK));')
    both('s30_p "blocks" (s30_ints (Array.to_list Q.blocks));',
         's30_p("blocks", &s30_ints(&qr::BLOCKS));')
    for v in range(-2, 43):
        both('s30_pi "raw%d" (Q.raw_modules (%d));' % (v, v),
             's30_pi("raw%d", qr::raw_modules(%d));' % (v, v))
        both('s30_try "cap%d" (fun () -> string_of_int (Q.data_capacity (%d)));' % (v, v),
             's30_try("cap%d", &mut || qr::data_capacity(%d).map(|n| n.to_string()));' % (v, v))
    for label, v in [("raw1m", 1000000), ("rawmax", MAXI), ("rawmin", MINI)]:
        both('s30_pi "%s" (Q.raw_modules (%d));' % (label, v),
             's30_pi("%s", qr::raw_modules(%d));' % (label, v))

def case_masks():
    for idx in range(-1, 9):
        both('s30_try "mask%d" (fun () -> s30_mask_grid Q.masks.(%d));' % (idx, idx),
             's30_try("mask%d", &mut || s30_mask_grid(%d));' % (idx, idx))
    for idx in range(8):
        for label, x, y in [("neg", -3, -2), ("maxmax", MAXI, MAXI),
                            ("max0", MAXI, 0), ("minmin", MINI, MINI)]:
            both('s30_pb "mask%d-%s" (Q.masks.(%d) (%d) (%d));' % (idx, label, idx, x, y),
                 's30_pb("mask%d-%s", qr::mask_at(%d, %d, %d).unwrap());'
                 % (idx, label, idx, x, y))

def case_bch_mul():
    for d, deg, g in [(8,10,0x537),(15,10,0x537),(7,12,0x1f25),(40,12,0x1f25),
                      (0,10,0x537),(5,0,0x537),(5,-1,0x537),(5,-63,0x537),
                      (1,62,0x537),(1,63,0x537),(1,64,0x537),(-1,10,0x537),
                      (MAXI,10,0x537),(3,10,0),(3,10,-1),(100,1,2),(100,2,3)]:
        both('s30_pi "bch-%d-%d-%d" (Q.bch (%d) (%d) (%d));' % (d, deg, g, d, deg, g),
             's30_pi("bch-%d-%d-%d", qr::bch(%d, %d, %d));' % (d, deg, g, d, deg, g))
    pairs = [(0,0),(1,1),(2,128),(255,255),(83,202),(256,2),(2,256),(-1,2),
             (2,-1),(MAXI,3),(3,MAXI),(1000000,1000000)]
    pairs += [((i*37+11) % 256, (i*91+7) % 256) for i in range(16)]
    for x, y in pairs:
        both('s30_pi "mul-%d-%d" (Q.multiply (%d) (%d));' % (x, y, x, y),
             's30_pi("mul-%d-%d", qr::multiply(%d, %d));' % (x, y, x, y))

def case_align():
    for v in [-14,-8,-7,-1,0,1,2,6,7,13,14,20,21,27,28,32,34,35,40,41,100]:
        for size in [v*4+17, 0, 21]:
            both('s30_try "align-%d-%d" (fun () -> s30_ints (Q.alignment_positions (%d) (%d)));'
                 % (v, size, v, size),
                 's30_try("align-%d-%d", &mut || qr::alignment_positions(%d, %d).map(|p| s30_ints(&p)));'
                 % (v, size, v, size))

def case_rs():
    for deg in [-1,0,1,2,7,10,18,30,40]:
        both('s30_try "divisor%d" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_divisor (%d))));'
             % (deg, deg),
             's30_try("divisor%d", &mut || qr::reed_solomon_divisor(%d).map(|p| s30_ints(&p)));'
             % (deg, deg))
    for label, data, div in [("e-e",[],[]),("1-e",[1],[]),("e-12",[],[1,2]),
                             ("123-12",[1,2,3],[1,2]),
                             ("bin",[255,0,128],[87,229,146]),
                             ("big",[300,-1],[1,2]),
                             ("neg",[-5,MAXI],[3,-2])]:
        od = ";".join(str(x) for x in data)
        ov = ";".join(str(x) for x in div)
        rd = ",".join(str(x) for x in data)
        rv = ",".join(str(x) for x in div)
        both('s30_try "rem-%s" (fun () -> s30_ints (Array.to_list (Q.reed_solomon_remainder [%s] [|%s|])));'
             % (label, od, ov),
             's30_try("rem-%s", &mut || qr::reed_solomon_remainder(&[%s], &[%s]).map(|p| s30_ints(&p)));'
             % (label, rd, rv))

def text_expr(kind, arg):
    """kind: lit bytes / rep (byte,n) / pat (n,seed) / range256"""
    if kind == "lit":
        return o_str(arg), r_str(arg)
    if kind == "rep":
        b, n = arg
        return "(s30_rep %d %d)" % (b, n), "&s30_rep(%d, %d)" % (b, n)
    if kind == "pat":
        n, seed = arg
        return "(s30_pat %d %d)" % (n, seed), "&s30_pat(%d, %d)" % (n, seed)
    if kind == "range256":
        return "(String.init 256 Char.chr)", "&s30_pat(256, 0).iter().enumerate().map(|(i, _)| i as u8).collect::<Vec<u8>>()"
    raise ValueError(kind)

def case_data_codewords():
    cases = [
        ("empty", "lit", b"", 1), ("A", "lit", b"A", 1),
        ("hello", "lit", b"HELLO WORLD", 1),
        ("exact17", "rep", (65,17), 1), ("over18", "rep", (65,18), 1),
        ("exact17v2", "rep", (65,17), 2),
        ("v9max", "rep", (66,230), 9), ("v9over", "rep", (66,231), 9),
        ("v10len", "rep", (66,231), 10),
        ("empty-v0", "lit", b"", 0), ("empty-v41", "lit", b"", 41),
        ("empty-vneg", "lit", b"", -1),
        ("bin", "lit", b"\x00\xff\x80\x01", 1),
        ("pat-v5", "pat", (106,7), 5), ("pat-v5over", "pat", (107,7), 5),
    ]
    for label, kind, arg, v in cases:
        o, r = text_expr(kind, arg)
        both('s30_try "dcw-%s" (fun () -> s30_ints (Q.data_codewords %s (%d)));' % (label, o, v),
             's30_try("dcw-%s", &mut || qr::data_codewords(%s, %d).map(|p| s30_ints(&p)));' % (label, r, v))

def case_add_ec():
    cases = [("v1", "lit", b"HELLO", 1), ("v6max", "rep", (67,134), 6),
             ("v10", "pat", (271,3), 10), ("v40max", "rep", (68,2953), 40)]
    for label, kind, arg, v in cases:
        o, r = text_expr(kind, arg)
        both('s30_try "aec-%s" (fun () -> s30_ints (Q.add_error_correction (Q.data_codewords %s (%d)) %d));'
             % (label, o, v, v),
             's30_try("aec-%s", &mut || qr::data_codewords(%s, %d).and_then(|d| qr::add_error_correction(&d, %d)).map(|p| s30_ints(&p)));'
             % (label, r, v, v))
    for label, data, v in [("short",[1,2],1),("empty",[],1),
                           ("long",list(range(100)),1),
                           ("v0",[],0),("v41",[],41),
                           ("negvals",[-1,256,300]+[7]*16,1)]:
        od = ";".join(str(x) for x in data)
        rd = ",".join(str(x) for x in data)
        both('s30_try "aec-%s" (fun () -> s30_ints (Q.add_error_correction [%s] (%d)));' % (label, od, v),
             's30_try("aec-%s", &mut || qr::add_error_correction(&[%s], %d).map(|p| s30_ints(&p)));' % (label, rd, v))

def case_draw_format():
    for mask in range(8):
        both('s30_format "fmt%d" %d 21;' % (mask, mask),
             's30_format("fmt%d", %d, 21);' % (mask, mask))
    for label, mask, size in [("fmt8",8,21),("fmtneg",-1,21),("fmt100",100,21),
                              ("fmt5",3,5),("fmt0",0,0),("fmtnegsize",2,-3),
                              ("fmt45",5,45)]:
        both('s30_format_calls "%s" (%d) (%d);' % (label, mask, size),
             's30_format_calls("%s", %d, %d);' % (label, mask, size))
    both('s30_rows "fmt0rows" (s30_format_grid 0 21);',
         's30_rows("fmt0rows", &s30_format_grid(0, 21));')
    both('s30_rows "fmt7rows" (s30_format_grid 7 21);',
         's30_rows("fmt7rows", &s30_format_grid(7, 21));')

def case_funcpat():
    for v in [1,2,6,7,10,32,40]:
        both('s30_funcpat "func%d" %d %d;' % (v, v, v*4+17),
             's30_funcpat("func%d", %d, %d);' % (v, v, v*4+17))
    for label, v, size in [("func-neg7",-7,21),("func-neg14",-14,21),
                           ("func-v1s10",1,10),("func-v7s10",7,10),
                           ("func-v0",0,17),("func-v41",41,181)]:
        both('s30_funcpat "%s" (%d) (%d);' % (label, v, size),
             's30_funcpat("%s", %d, %d);' % (label, v, size))
    both('s30_funcpat_rows "func1rows" 1 21;',
         's30_funcpat_rows("func1rows", 1, 21);')
    both('s30_funcpat_rows "func7rows" 7 45;',
         's30_funcpat_rows("func7rows", 7, 45);')

def spec(rows):
    return rows

def case_draw_codewords():
    cases = [
        ("5-none", ["00000"]*5, ["00000"]*5, [0xff,0x80]),
        ("5-allres", ["00000"]*5, ["11111"]*5, [0xff]),
        ("1", ["0"], ["0"], [0xff]),
        ("0", [], [], [0xff]),
        ("7", ["0000000"]*7, ["0000000"]*7, [0b10101010,0b01010101,0xff,0x00]),
        ("negcw", ["00000"]*5, ["00000"]*5, [-1,256,300]),
        ("checker-res", ["0000000"]*7,
         ["1010101","0101010","1010101","0101010","1010101","0101010","1010101"],
         [0xff]*10),
        ("longcw", ["000"]*3, ["000"]*3, [0xff]*20),
        ("emptycw", ["00000"]*5, ["00000"]*5, []),
        ("ragged-m", ["00","0"], ["00","00"], [0xff]),
        ("ragged-r", ["00","00"], ["00","0"], [0xff]),
        ("short-r", ["000","000","000"], ["000"], [0xff,0xff]),
        ("preset", ["11111"]*5, ["00000"]*5, [0x00]),
    ]
    for label, m, r, cw in cases:
        om = ";".join(o_str(x.encode()) for x in m)
        orr = ";".join(o_str(x.encode()) for x in r)
        ocw = ";".join(str(x) for x in cw)
        rm = ",".join('"%s"' % x for x in m)
        rr = ",".join('"%s"' % x for x in r)
        rcw = ",".join(str(x) for x in cw)
        both('s30_drawcw "dcw2-%s" [%s] [%s] [%s];' % (label, om, orr, ocw),
             's30_drawcw("dcw2-%s", &[%s], &[%s], &[%s]);' % (label, rm, rr, rcw))

def case_penalty():
    lines = [("empty",""),("one-dark","1"),("one-light","0"),
             ("5dark","11111"),("6dark","111111"),
             ("21light","0"*21),("21dark","1"*21),
             ("alt21","10"*10+"1"),
             ("finder","00001011101010000"),
             ("finder-edge","10111010000"),
             ("runs","1111100000111111000001111111")]
    for label, line in lines:
        both('s30_pi "lp-%s" (Q.line_penalty (s30_parse_row %s));' % (label, o_str(line.encode())),
             's30_pi("lp-%s", qr::line_penalty(&s30_parse_row("%s")));' % (label, line))
    mats = [("empty",[]),("1dark",["1"]),("1light",["0"]),
            ("2x2dark",["11","11"]),("21light",["0"*21]*21),
            ("21dark",["1"*21]*21),
            ("checker21",[("10"*10+"1") if i%2==0 else ("01"*10+"0") for i in range(21)]),
            ("ragged",["10","1"]),("rect35",["11111"]*3),
            ("rect53",["111"]*5),("mixed",["101","010","101"])]
    for label, m in mats:
        om = ";".join(o_str(x.encode()) for x in m)
        rm = ",".join('"%s"' % x for x in m)
        both('s30_try "pen-%s" (fun () -> string_of_int (Q.penalty (s30_parse [%s])));' % (label, om),
             's30_try("pen-%s", &mut || qr::penalty(&s30_parse(&[%s])).map(|n| n.to_string()));' % (label, rm))

def case_border_escape():
    m3 = ["101","010","110"]
    for border in [0,1,2,-1,-2,-10]:
        om = ";".join(o_str(x.encode()) for x in m3)
        rm = ",".join('"%s"' % x for x in m3)
        both('s30_try "border%d" (fun () -> s30_rows_str (Q.add_border (s30_parse [%s]) (%d)));'
             % (border, om, border),
             's30_try("border%d", &mut || qr::add_border(&s30_parse(&[%s]), %d).map(|m| s30_rows_str(&m)));'
             % (border, rm, border))
    for label, m, border in [("empty1",[],1),("empty0",[],0),("emptyneg",[],-1),
                             ("ragged0",["11","1"],0),("ragged1",["11","1"],1),
                             ("longrow",["111","111"],0)]:
        om = ";".join(o_str(x.encode()) for x in m)
        rm = ",".join('"%s"' % x for x in m)
        both('s30_try "border-%s" (fun () -> s30_rows_str (Q.add_border (s30_parse [%s]) (%d)));'
             % (label, om, border),
             's30_try("border-%s", &mut || qr::add_border(&s30_parse(&[%s]), %d).map(|m| s30_rows_str(&m)));'
             % (label, rm, border))
    for label, s in [("empty",b""),("plain",b"plain"),("specials",b'a&b"c<d>e'),
                     ("single",b"'single'"),("bin",b"\x00\xff&"),
                     ("already",b"&amp; already"),("all",b'&"<>&"<>')]:
        both('s30_p "esc-%s" (s30_hex (Q.escape_attribute %s));' % (label, o_str(s)),
             's30_p("esc-%s", &s30_hex(&qr::escape_attribute(%s)));' % (label, r_str(s)))

def case_encode():
    texts = [("empty","lit",b""),("a","lit",b"a"),("hello","lit",b"HELLO WORLD"),
             ("url","lit",b"https://example.com/path?q=1&r=2"),
             ("utf8","lit","café 中文 🎉".encode()),
             ("bin256","range256",None),
             ("nuls","rep",(0,20)),("spaces","rep",(32,17)),
             ("newlines","lit",b"line1\nline2\r\n\ttab")]
    for label, kind, arg in texts:
        o, r = text_expr(kind, arg)
        both('s30_enc "enc-%s" %s;' % (label, o),
             's30_enc("enc-%s", %s);' % (label, r))
    for v, n in enumerate(MAXBYTES, start=1):
        both('s30_enc "enc-v%dmax" (s30_rep 65 %d);' % (v, n),
             's30_enc("enc-v%dmax", &s30_rep(65, %d));' % (v, n))
        both('s30_enc "enc-v%dmax1" (s30_rep 65 %d);' % (v, n+1),
             's30_enc("enc-v%dmax1", &s30_rep(65, %d));' % (v, n+1))
    for v in [1,5,9,10,20,32,40]:
        n = MAXBYTES[v-1]
        both('s30_enc "enc-pat-v%d" (s30_pat %d %d);' % (v, n, v),
             's30_enc("enc-pat-v%d", &s30_pat(%d, %d));' % (v, n, v))
    for i in range(40):
        both('s30_enc "enc-maskprobe%d" (Printf.sprintf "mask-probe-%d-%%s" (String.make %d \'x\'));'
             % (i, i, i % 37),
             's30_enc("enc-maskprobe%d", format!("mask-probe-%d-{}", "x".repeat(%d)).as_bytes());'
             % (i, i, i % 37))
    for label, kind, arg in [("empty","lit",b""),("A","lit",b"A"),
                             ("utf8","lit","café 中文 🎉".encode())]:
        o, r = text_expr(kind, arg)
        both('s30_enc_rows "encrows-%s" %s;' % (label, o),
             's30_enc_rows("encrows-%s", %s);' % (label, r))
    both('s30_enc_rows "encrows-v7pat" (s30_pat 154 7);',
         's30_enc_rows("encrows-v7pat", &s30_pat(154, 7));')
    o, r = text_expr("range256", None)
    both('s30_enc_rows "encrows-bin256" %s;' % o,
         's30_enc_rows("encrows-bin256", %s);' % r)

def case_render():
    svg = [("empty-default",1,b"black",b"white","lit",b""),
           ("A-border0",0,b"black",b"white","lit",b"A"),
           ("A-border2",2,b"black",b"white","lit",b"A"),
           ("A-neg1",-1,b"black",b"white","lit",b"A"),
           ("A-neg10",-10,b"black",b"white","lit",b"A"),
           ("A-neg11",-11,b"black",b"white","lit",b"A"),
           ("colors",1,b'#000"&<>',b"","lit",b"A"),
           ("bincolor",1,b"\x00\xff&",b"\x01","lit",b"A"),
           ("utf8",1,b"black",b"white","lit","café".encode()),
           ("big",1,b"black",b"white","rep",(65,2953)),
           ("toolong",1,b"black",b"white","rep",(65,2954))]
    for label, border, black, white, kind, arg in svg:
        o, r = text_expr(kind, arg)
        both('s30_try "svg-%s" (fun () -> s30_bytes_str (Q.render_svg ~border:(%d) ~black_color:%s ~white_color:%s %s));'
             % (label, border, o_str(black), o_str(white), o),
             's30_try("svg-%s", &mut || qr::render_svg(%d, %s, %s, %s).map(|s| s30_bytes_str(&s)));'
             % (label, border, r_str(black), r_str(white), r))
    both('s30_try "svg-default" (fun () -> s30_bytes_str (Q.render_svg "A"));',
         's30_try("svg-default", &mut || qr::render_svg_default(b"A").map(|s| s30_bytes_str(&s)));')
    uni = [("empty-default",1,"lit",b""),("A-border0",0,"lit",b"A"),
           ("A-border2",2,"lit",b"A"),("A-neg1",-1,"lit",b"A"),
           ("A-neg10",-10,"lit",b"A"),("A-neg11",-11,"lit",b"A"),
           ("utf8",1,"lit","café 中文".encode()),
           ("big",1,"rep",(65,2953)),("toolong",1,"rep",(65,2954))]
    for label, border, kind, arg in uni:
        o, r = text_expr(kind, arg)
        both('s30_try "uni-%s" (fun () -> s30_bytes_str (Q.render_unicode_compact ~border:(%d) %s));'
             % (label, border, o),
             's30_try("uni-%s", &mut || qr::render_unicode_compact(%d, %s).map(|s| s30_bytes_str(&s)));'
             % (label, border, r))
    both('s30_try "uni-default" (fun () -> s30_bytes_str (Q.render_unicode_compact "A"));',
         's30_try("uni-default", &mut || qr::render_unicode_compact_default(b"A").map(|s| s30_bytes_str(&s)));')

for fn in [case_tables, case_masks, case_bch_mul, case_align, case_rs,
           case_data_codewords, case_add_ec, case_draw_format, case_funcpat,
           case_draw_codewords, case_penalty, case_border_escape,
           case_encode, case_render]:
    fn()

ORACLE_HEAD = '''(* Slice 30 differential driver (oracle side): qr
   (416 lines, no dependencies). Scenario-for-scenario
   mirror of slice30_qr_rattle.inc, generated by
   gen_inc.py from one case table. Matrices print as
   size/dark/FNV-1a-64 hash plus full rows for selected
   cases; bytes print hex; raises print the
   Invalid_argument payload (or Division_by_zero) hex.
   Compile beside a verbatim copy of cat-sla lib/qr.ml:
   ocamlc -w -a -thread -I +unix -o oracle30_qr
     unix.cma threads.cma qr.ml oracle_main30_qr.ml
   where oracle_main30_qr.ml is this file plus
   let () = slice30_qr_run (). *)
module Q = Qr

let s30_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s30_p l s = Printf.printf "%s %s\\n" l s
let s30_pi l i = Printf.printf "%s %d\\n" l i
let s30_pb l b = Printf.printf "%s %b\\n" l b

let s30_try l f =
  Printf.printf "%s %s\\n" l
    (try "ok " ^ f ()
     with
     | Invalid_argument m -> "err " ^ s30_hex m
     | Division_by_zero -> "err " ^ s30_hex "Division_by_zero")

let s30_ints l = "[" ^ String.concat "," (List.map string_of_int l) ^ "]"
let s30_rep b n = String.make n (Char.chr b)
let s30_pat n seed =
  String.init n (fun i -> Char.chr ((i * 31 + seed) land 255))

let s30_hash m =
  let h = ref 0xcbf29ce484222325L in
  let mix x =
    h := Int64.mul (Int64.logxor !h (Int64.of_int x)) 0x100000001b3L
  in
  mix (Array.length m);
  Array.iter
    (fun row ->
      mix (Array.length row);
      Array.iter (fun c -> mix (if c then 1 else 0)) row)
    m;
  Printf.sprintf "%016Lx" !h

let s30_dark m =
  Array.fold_left
    (fun a row -> Array.fold_left (fun a c -> a + if c then 1 else 0) a row)
    0 m

let s30_matrix_str m =
  Printf.sprintf "size=%d dark=%d hash=%s" (Array.length m) (s30_dark m)
    (s30_hash m)

let s30_row_str row =
  String.concat "" (List.map (fun c -> if c then "1" else "0") (Array.to_list row))

let s30_rows l m =
  Array.iteri (fun y row -> Printf.printf "%s.r%d %s\\n" l y (s30_row_str row)) m

let s30_rows_str m =
  String.concat "/" (Array.to_list (Array.map s30_row_str m))

let s30_bytes_str s =
  Printf.sprintf "len=%d hex=%s" (String.length s) (s30_hex s)

let s30_parse_row s = Array.init (String.length s) (fun i -> s.[i] = '1')
let s30_parse rows = Array.of_list (List.map s30_parse_row rows)

let s30_mask_grid mask =
  let rows =
    List.init 6 (fun y ->
        String.concat ""
          (List.init 6 (fun x -> if mask x y then "1" else "0")))
  in
  String.concat "/" rows
  ^ " neg="
  ^ String.concat ""
      (List.map
         (fun (x, y) -> if mask x y then "1" else "0")
         [ (-1, 0); (0, -1); (-3, -2); (100, 100) ])

let s30_format_grid mask size =
  let g = Array.make_matrix size size false in
  Q.draw_format mask size (fun x y d -> g.(y).(x) <- d);
  g

let s30_format l mask size =
  s30_try l (fun () -> s30_matrix_str (s30_format_grid mask size))

let s30_format_calls l mask size =
  let calls = ref [] in
  Q.draw_format mask size (fun x y d -> calls := (x, y, d) :: !calls);
  s30_p l
    (String.concat ";"
       (List.map
          (fun (x, y, d) -> Printf.sprintf "%d,%d,%d" x y (if d then 1 else 0))
          (List.rev !calls)))

let s30_funcpat_gen v size =
  let g = Array.make_matrix (max size 0) (max size 0) false in
  let r = Array.make_matrix (max size 0) (max size 0) false in
  let oob = ref 0 in
  let result =
    try
      Q.draw_function_patterns v size (fun x y d ->
          if x >= 0 && y >= 0 && x < size && y < size then begin
            g.(y).(x) <- d;
            r.(y).(x) <- true
          end
          else incr oob);
      "ok"
    with
    | Invalid_argument m -> "err " ^ s30_hex m
    | Division_by_zero -> "err " ^ s30_hex "Division_by_zero"
  in
  (result, g, r, !oob)

let s30_funcpat l v size =
  let result, g, r, oob = s30_funcpat_gen v size in
  Printf.printf "%s %s %s reserved=%d oob=%d\\n" l result (s30_matrix_str g)
    (s30_dark r) oob

let s30_funcpat_rows l v size =
  let result, g, _r, _oob = s30_funcpat_gen v size in
  Printf.printf "%s %s %s\\n" l result (s30_matrix_str g);
  s30_rows l g

let s30_drawcw l mrows rrows cw =
  let m = s30_parse mrows in
  let r = s30_parse rrows in
  let result =
    try
      Q.draw_codewords m r cw;
      "ok"
    with
    | Invalid_argument msg -> "err " ^ s30_hex msg
    | Division_by_zero -> "err " ^ s30_hex "Division_by_zero"
  in
  Printf.printf "%s %s rows=%s\\n" l result (s30_rows_str m)

let s30_enc l text =
  s30_try l (fun () -> s30_matrix_str (Q.encode text))

let s30_enc_rows l text =
  s30_enc l text;
  s30_rows l (Q.encode text)

let slice30_qr_run () =
'''

RATTLE_HEAD = '''// Slice 30 differential driver (Rattle side): qr.
// Scenario-for-scenario mirror of
// slice30_qr_oracle.inc, generated by gen_inc.py from
// one case table. Expects the driver root to declare
// pub mod qr; before this file. Matrices print as
// size/dark/FNV-1a-64 hash plus full rows for selected
// cases; bytes print hex; Err payloads print hex.


fn s30_hex(s: &[u8]) -> String {
    let mut out = String::new();
    for c in s {
        out.push_str(&format!("{:02x}", c));
    }
    out
}

fn s30_p(label: &str, s: &str) {
    println!("{} {}", label, s);
}
fn s30_pi(label: &str, i: i64) {
    println!("{} {}", label, i);
}
fn s30_pb(label: &str, b: bool) {
    println!("{} {}", label, b);
}

fn s30_try(label: &str, f: &mut dyn FnMut() -> Result<String, Vec<u8>>) {
    match f() {
        Ok(s) => println!("{} ok {}", label, s),
        Err(e) => println!("{} err {}", label, s30_hex(&e)),
    }
}

fn s30_ints(l: &[i64]) -> String {
    let mut out = String::from("[");
    for (i, n) in l.iter().enumerate() {
        if i > 0 {
            out.push_str(",");
        }
        out.push_str(&n.to_string());
    }
    out.push_str("]");
    out
}

fn s30_rep(b: u8, n: usize) -> Vec<u8> {
    vec![b; n]
}

fn s30_pat(n: usize, seed: i64) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    let mut i = 0;
    while i < n {
        out.push(((i as i64 * 31 + seed) & 255) as u8);
        i += 1;
    }
    out
}

fn s30_hash(m: &Vec<Vec<bool>>) -> String {
    let mut h: u64 = 0xcbf29ce484222325;
    let mut mix = |x: u64| {
        h = (h ^ x).wrapping_mul(0x100000001b3);
    };
    mix(m.len() as u64);
    for row in m {
        mix(row.len() as u64);
        for c in row {
            mix(if *c { 1 } else { 0 });
        }
    }
    format!("{:016x}", h)
}

fn s30_dark(m: &Vec<Vec<bool>>) -> i64 {
    let mut n = 0;
    for row in m {
        for c in row {
            if *c {
                n += 1;
            }
        }
    }
    n
}

fn s30_matrix_str(m: &Vec<Vec<bool>>) -> String {
    format!("size={} dark={} hash={}", m.len(), s30_dark(m), s30_hash(m))
}

fn s30_row_str(row: &Vec<bool>) -> String {
    let mut out = String::new();
    for c in row {
        out.push_str(if *c { "1" } else { "0" });
    }
    out
}

fn s30_rows(label: &str, m: &Vec<Vec<bool>>) {
    for (y, row) in m.iter().enumerate() {
        println!("{}.r{} {}", label, y, s30_row_str(row));
    }
}

fn s30_rows_str(m: &Vec<Vec<bool>>) -> String {
    let mut out = String::new();
    for (i, row) in m.iter().enumerate() {
        if i > 0 {
            out.push_str("/");
        }
        out.push_str(&s30_row_str(row));
    }
    out
}

fn s30_bytes_str(s: &[u8]) -> String {
    format!("len={} hex={}", s.len(), s30_hex(s))
}

fn s30_parse_row(s: &str) -> Vec<bool> {
    s.bytes().map(|c| c == b'1').collect()
}

fn s30_parse(rows: &[&str]) -> Vec<Vec<bool>> {
    rows.iter().map(|r| s30_parse_row(r)).collect()
}

fn s30_mask_grid(index: i64) -> Result<String, Vec<u8>> {
    let mut rows: Vec<String> = Vec::new();
    for y in 0..6 {
        let mut row = String::new();
        for x in 0..6 {
            row.push_str(if qr::mask_at(index, x, y)? { "1" } else { "0" });
        }
        rows.push(row);
    }
    let mut neg = String::new();
    for (x, y) in [(-1, 0), (0, -1), (-3, -2), (100, 100)] {
        neg.push_str(if qr::mask_at(index, x, y)? { "1" } else { "0" });
    }
    Ok(format!("{} neg={}", rows.join("/"), neg))
}

fn s30_format_grid(mask: i64, size: i64) -> Vec<Vec<bool>> {
    let mut g = vec![vec![false; size as usize]; size as usize];
    {
        let mut set = |x: i64, y: i64, d: bool| {
            g[y as usize][x as usize] = d;
        };
        qr::draw_format(mask, size, &mut set);
    }
    g
}

fn s30_format(label: &str, mask: i64, size: i64) {
    s30_try(label, &mut || Ok(s30_matrix_str(&s30_format_grid(mask, size))));
}

fn s30_format_calls(label: &str, mask: i64, size: i64) {
    let mut calls: Vec<String> = Vec::new();
    {
        let mut set = |x: i64, y: i64, d: bool| {
            calls.push(format!("{},{},{}", x, y, if d { 1 } else { 0 }));
        };
        qr::draw_format(mask, size, &mut set);
    }
    s30_p(label, &calls.join(";"));
}

fn s30_funcpat_gen(
    v: i64,
    size: i64,
) -> (String, Vec<Vec<bool>>, Vec<Vec<bool>>, i64) {
    let n = size.max(0) as usize;
    let mut g = vec![vec![false; n]; n];
    let mut r = vec![vec![false; n]; n];
    let mut oob = 0;
    let result = {
        let mut set = |x: i64, y: i64, d: bool| {
            if x >= 0 && y >= 0 && x < size && y < size {
                g[y as usize][x as usize] = d;
                r[y as usize][x as usize] = true;
            } else {
                oob += 1;
            }
        };
        match qr::draw_function_patterns(v, size, &mut set) {
            Ok(()) => "ok".to_string(),
            Err(e) => format!("err {}", s30_hex(&e)),
        }
    };
    (result, g, r, oob)
}

fn s30_funcpat(label: &str, v: i64, size: i64) {
    let (result, g, r, oob) = s30_funcpat_gen(v, size);
    println!(
        "{} {} {} reserved={} oob={}",
        label,
        result,
        s30_matrix_str(&g),
        s30_dark(&r),
        oob
    );
}

fn s30_funcpat_rows(label: &str, v: i64, size: i64) {
    let (result, g, _r, _oob) = s30_funcpat_gen(v, size);
    println!("{} {} {}", label, result, s30_matrix_str(&g));
    s30_rows(label, &g);
}

fn s30_drawcw(label: &str, mrows: &[&str], rrows: &[&str], cw: &[i64]) {
    let mut m = s30_parse(mrows);
    let r = s30_parse(rrows);
    let result = match qr::draw_codewords(&mut m, &r, cw) {
        Ok(()) => "ok".to_string(),
        Err(e) => format!("err {}", s30_hex(&e)),
    };
    println!("{} {} rows={}", label, result, s30_rows_str(&m));
}

fn s30_enc(label: &str, text: &[u8]) {
    s30_try(label, &mut || {
        qr::encode(text).map(|m| s30_matrix_str(&m))
    });
}

fn s30_enc_rows(label: &str, text: &[u8]) {
    s30_enc(label, text);
    let m = qr::encode(text).unwrap();
    s30_rows(label, &m);
}

fn slice30_qr_run() {
'''

oracle_inc = ORACLE_HEAD + "\n".join("  " + s for s in oracle) + "\n  ()\n"
rattle_inc = RATTLE_HEAD + "\n".join("    " + s for s in rattle) + "\n}\n"

with open(os.path.join(HERE, "slice30_qr_oracle.inc"), "w") as f:
    f.write(oracle_inc)
with open(os.path.join(HERE, "slice30_qr_rattle.inc"), "w") as f:
    f.write(rattle_inc)
with open(os.path.join(HERE, "oracle_main30_qr.ml"), "w") as f:
    f.write(oracle_inc + "\nlet () = slice30_qr_run ()\n")
with open(os.path.join(HERE, "driver30_qr.rt"), "w") as f:
    f.write("pub mod qr;\n" + rattle_inc +
            "\nfn main() {\n    slice30_qr_run();\n}\n")
print("cases", len(oracle), len(rattle))
