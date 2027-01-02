(* Probe for Qr oracle semantics (slice 30). Compile beside verbatim
   qr.ml: ocamlc -w -a -thread -I +unix -o probe_qr unix.cma
   threads.cma qr.ml probe_qr.ml *)
module Q = Qr

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let exn f =
  try "ok:" ^ f ()
  with e -> "exn:" ^ Printexc.to_string e

let ints l = String.concat "," (List.map string_of_int l)
let bools l = String.concat "" (List.map (fun b -> if b then "1" else "0") l)

let hash_matrix m =
  (* FNV-1a 64 over size + cells *)
  let h = ref 0xcbf29ce484222325L in
  let mix x =
    h := Int64.mul (Int64.logxor !h (Int64.of_int x)) 0x100000001b3L
  in
  mix (Array.length m);
  Array.iter (fun row -> mix (Array.length row); Array.iter (fun c -> mix (if c then 1 else 0)) row) m;
  Printf.sprintf "%016Lx" !h

let dark m =
  Array.fold_left (fun a row -> Array.fold_left (fun a c -> a + if c then 1 else 0) a row) 0 m

let show_encode label text =
  Printf.printf "enc %s len=%d %s\n" label (String.length text)
    (exn (fun () ->
       let m = Q.encode text in
       let size = Array.length m in
       Printf.sprintf "size=%d ver=%d dark=%d hash=%s" size ((size - 17) / 4)
         (dark m) (hash_matrix m)))

let max_bytes v =
  let cap = Q.data_capacity v in
  (cap * 8 - 4 - (if v < 10 then 8 else 16)) / 8

let () =
  Printf.printf "== tables ==\n";
  Printf.printf "ecc %s\n" (ints (Array.to_list Q.ecc_per_block));
  Printf.printf "blocks %s\n" (ints (Array.to_list Q.blocks));
  for v = -2 to 42 do
    Printf.printf "ver %d raw=%s cap=%s maxbytes=%s\n" v
      (exn (fun () -> string_of_int (Q.raw_modules v)))
      (exn (fun () -> string_of_int (Q.data_capacity v)))
      (if v >= 1 && v <= 40 then string_of_int (max_bytes v) else "-")
  done;
  Printf.printf "raw huge %s %s %s\n"
    (exn (fun () -> string_of_int (Q.raw_modules 1000000)))
    (exn (fun () -> string_of_int (Q.raw_modules max_int)))
    (exn (fun () -> string_of_int (Q.raw_modules min_int)));
  Printf.printf "== masks truth (x,y in 0..5) ==\n";
  Array.iteri
    (fun i mask ->
      let rows =
        List.init 6 (fun y -> bools (List.init 6 (fun x -> mask x y)))
      in
      Printf.printf "mask %d %s neg=%s\n" i (String.concat "/" rows)
        (bools [ mask (-1) 0; mask 0 (-1); mask (-3) (-2); mask 100 100 ]))
    Q.masks;
  Printf.printf "== bch ==\n";
  List.iter
    (fun (d, deg, g) ->
      Printf.printf "bch %d %d %d = %s\n" d deg g
        (exn (fun () -> string_of_int (Q.bch d deg g))))
    [ (0x08, 10, 0x537); (0x0f, 10, 0x537); (7, 12, 0x1f25); (40, 12, 0x1f25);
      (0, 10, 0x537); (5, 0, 0x537); (5, -1, 0x537); (5, -63, 0x537);
      (1, 62, 0x537); (1, 63, 0x537); (1, 64, 0x537); (-1, 10, 0x537);
      (max_int, 10, 0x537); (3, 10, 0); (3, 10, -1) ];
  Printf.printf "== alignment ==\n";
  List.iter
    (fun v ->
      List.iter
        (fun size ->
          Printf.printf "align v=%d size=%d %s\n" v size
            (exn (fun () -> ints (Q.alignment_positions v size))))
        [ v * 4 + 17; 0; 21 ])
    [ -7; -1; 0; 1; 2; 6; 7; 13; 14; 20; 21; 27; 28; 32; 34; 35; 40; 41; 100 ];
  Printf.printf "== multiply ==\n";
  List.iter
    (fun (x, y) ->
      Printf.printf "mul %d %d = %s\n" x y
        (exn (fun () -> string_of_int (Q.multiply x y))))
    [ (0, 0); (1, 1); (2, 128); (255, 255); (0x53, 0xca); (256, 2); (2, 256);
      (-1, 2); (2, -1); (max_int, 3); (3, max_int); (1000000, 1000000) ];
  Printf.printf "== reed solomon ==\n";
  List.iter
    (fun deg ->
      Printf.printf "divisor %d %s\n" deg
        (exn (fun () -> ints (Array.to_list (Q.reed_solomon_divisor deg)))))
    [ -1; 0; 1; 2; 7; 10; 30 ];
  List.iter
    (fun (data, div) ->
      Printf.printf "remainder data=[%s] div=[%s] %s\n" (ints data) (ints div)
        (exn (fun () ->
           ints (Array.to_list (Q.reed_solomon_remainder data (Array.of_list div))))))
    [ ([], []); ([1], []); ([], [1; 2]); ([1; 2; 3], [1; 2]);
      ([255; 0; 128], [87; 229; 146]); ([300; -1], [1; 2]) ];
  Printf.printf "== data_codewords ==\n";
  List.iter
    (fun (label, text, v) ->
      Printf.printf "dcw %s v=%d len=%d %s\n" label v (String.length text)
        (exn (fun () ->
           let cw = Q.data_codewords text v in
           Printf.sprintf "n=%d [%s]" (List.length cw) (ints cw))))
    [ ("empty", "", 1); ("A", "A", 1); ("hello", "HELLO WORLD", 1);
      ("exact17", String.make 17 'A', 1); ("over18", String.make 18 'A', 1);
      ("exact17v2", String.make 17 'A', 2);
      ("v9max", String.make (max_bytes 9) 'B', 9);
      ("v9max+1", String.make (max_bytes 9 + 1) 'B', 9);
      ("v10len", String.make (max_bytes 9 + 1) 'B', 10);
      ("empty-v0", "", 0); ("empty-v41", "", 41); ("empty-v-1", "", -1);
      ("bin", "\x00\xff\x80\x01", 1) ];
  Printf.printf "== add_error_correction ==\n";
  List.iter
    (fun (label, data, v) ->
      Printf.printf "aec %s v=%d n=%d %s\n" label v (List.length data)
        (exn (fun () ->
           let cw = Q.add_error_correction data v in
           Printf.sprintf "n=%d [%s]" (List.length cw)
             (ints (List.filteri (fun i _ -> i < 30) cw)))))
    [ ("v1", Q.data_codewords "HELLO" 1, 1);
      ("v6", Q.data_codewords (String.make (max_bytes 6) 'C') 6, 6);
      ("short", [1; 2], 1); ("empty", [], 1);
      ("long", List.init 100 (fun i -> i), 1);
      ("v0", [], 0); ("v41", [], 41) ];
  Printf.printf "== encode sizes / capacity boundaries ==\n";
  List.iter (fun (l, t) -> show_encode l t)
    [ ("empty", ""); ("a", "a"); ("hello", "HELLO WORLD");
      ("url", "https://example.com/path?q=1&r=2");
      ("utf8", "caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x8e\x89");
      ("bin256", String.init 256 Char.chr);
      ("nuls", String.make 20 '\x00');
      ("spaces", String.make 17 ' ') ];
  for v = 1 to 40 do
    let n = max_bytes v in
    show_encode (Printf.sprintf "v%dmax" v) (String.make n 'A');
    show_encode (Printf.sprintf "v%dmax+1" v) (String.make (n + 1) 'A')
  done;
  show_encode "toolong" (String.make (max_bytes 40 + 1) 'A');
  show_encode "toolong2" (String.make 10000 'A');
  Printf.printf "== mask choice / penalties ==\n";
  let chosen = Array.make 8 0 in
  for i = 0 to 199 do
    let text = Printf.sprintf "mask-probe-%d-%s" i (String.make (i mod 37) 'x') in
    (* replicate candidate construction with exposed internals *)
    let version =
      let rec find v =
        if 4 + (if v < 10 then 8 else 16) + String.length text * 8
           <= Q.data_capacity v * 8 then v else find (v + 1)
      in find 1
    in
    let size = version * 4 + 17 in
    let modules = Array.make_matrix size size false in
    let reserved = Array.make_matrix size size false in
    Q.draw_function_patterns version size (fun x y d ->
      modules.(y).(x) <- d; reserved.(y).(x) <- true);
    Q.draw_codewords modules reserved
      (Q.add_error_correction (Q.data_codewords text version) version);
    let scores =
      Array.mapi
        (fun index mask ->
          let masked =
            Array.mapi (fun y row ->
              Array.mapi (fun x d -> d <> ((not reserved.(y).(x)) && mask x y)) row)
              modules
          in
          Q.draw_format index size (fun x y d -> masked.(y).(x) <- d);
          Q.penalty masked)
        Q.masks
    in
    let best = ref 0 in
    for j = 1 to 7 do if scores.(j) < scores.(!best) then best := j done;
    chosen.(!best) <- chosen.(!best) + 1;
    if i < 12 then
      Printf.printf "pen %d ver=%d scores=[%s] best=%d enc_hash=%s\n" i version
        (ints (Array.to_list scores)) !best (hash_matrix (Q.encode text))
  done;
  Printf.printf "mask chosen counts over 200: %s\n" (ints (Array.to_list chosen));
  Printf.printf "== format / version info extraction ==\n";
  for mask = 0 to 7 do
    let size = 21 in
    let g = Array.make_matrix size size false in
    Q.draw_format mask size (fun x y d -> g.(y).(x) <- d);
    let bit i =
      if i <= 5 then g.(i).(8)
      else if i = 6 then g.(7).(8)
      else if i = 7 then g.(8).(8)
      else if i = 8 then g.(8).(7)
      else g.(8).(14 - i)
    in
    let bits = List.fold_left (fun a i -> a lor ((if bit i then 1 else 0) lsl i)) 0
        (List.init 15 (fun i -> i)) in
    Printf.printf "format mask=%d bits=0x%04x darkmod=%b copy2=%s\n" mask bits
      g.(size - 8).(8)
      (bools (List.init 8 (fun i -> g.(8).(size - 1 - i))
              @ List.init 7 (fun i -> g.(size - 15 + 8 + i).(8))))
  done;
  List.iter
    (fun v ->
      let size = v * 4 + 17 in
      let g = Array.make_matrix size size false in
      let r = Array.make_matrix size size false in
      Q.draw_function_patterns v size (fun x y d -> g.(y).(x) <- d; r.(y).(x) <- true);
      let reserved_count = dark r in
      let vbits =
        if v >= 7 then
          List.fold_left (fun a i ->
            a lor ((if g.(i / 3).(size - 11 + (i mod 3)) then 1 else 0) lsl i))
            0 (List.init 18 (fun i -> i))
        else -1
      in
      Printf.printf "funcpat v=%d size=%d reserved=%d dark=%d hash=%s vbits=0x%x bch=0x%x\n"
        v size reserved_count (dark g) (hash_matrix g) vbits
        (if v >= 7 then Q.bch v 12 0x1f25 else -1))
    [ 1; 2; 6; 7; 10; 32; 40 ];
  Printf.printf "draw_format small sizes: %s %s\n"
    (exn (fun () ->
       let calls = ref [] in
       Q.draw_format 3 5 (fun x y d -> calls := (x, y, d) :: !calls);
       string_of_int (List.length !calls)))
    (exn (fun () ->
       Q.draw_function_patterns 1 10 (fun _ _ _ -> ());
       "done"));
  Printf.printf "== draw_codewords ==\n";
  List.iter
    (fun (label, size, reserved_all, cw) ->
      Printf.printf "dcw2 %s %s\n" label
        (exn (fun () ->
           let m = Array.make_matrix size size false in
           let r = Array.make_matrix size size reserved_all in
           Q.draw_codewords m r cw;
           Printf.sprintf "dark=%d hash=%s rows=%s" (dark m) (hash_matrix m)
             (String.concat "/" (Array.to_list (Array.map (fun row -> bools (Array.to_list row)) m))))))
    [ ("5-none", 5, false, [0xff; 0x80]); ("5-allres", 5, true, [0xff]);
      ("1", 1, false, [0xff]); ("0", 0, false, [0xff]);
      ("7", 7, false, [0b10101010; 0b01010101; 0xff; 0x00]);
      ("negcw", 5, false, [-1; 256; 300]) ];
  Printf.printf "draw_codewords ragged %s\n"
    (exn (fun () ->
       let m = [| [|false; false|]; [|false|] |] in
       let r = [| [|false; false|]; [|false; false|] |] in
       Q.draw_codewords m r [0xff]; "done"));
  Printf.printf "== line_penalty / penalty ==\n";
  List.iter
    (fun (label, line) ->
      Printf.printf "lp %s n=%d %s\n" label (List.length line)
        (exn (fun () -> string_of_int (Q.line_penalty (Array.of_list line)))))
    [ ("empty", []); ("one-dark", [true]); ("one-light", [false]);
      ("5dark", List.init 5 (fun _ -> true));
      ("6dark", List.init 6 (fun _ -> true));
      ("21light", List.init 21 (fun _ -> false));
      ("21dark", List.init 21 (fun _ -> true));
      ("alt21", List.init 21 (fun i -> i mod 2 = 0));
      ("finder", [false;false;false;false; true;false;true;true;true;false;true;
                  false;false;false;false]);
      ("finder-edge", [true;false;true;true;true;false;true;
                       false;false;false;false]) ];
  List.iter
    (fun (label, m) ->
      Printf.printf "penalty %s %s\n" label
        (exn (fun () -> string_of_int (Q.penalty m))))
    [ ("empty", [||]); ("1dark", [|[|true|]|]); ("1light", [|[|false|]|]);
      ("2x2dark", Array.make_matrix 2 2 true);
      ("21light", Array.make_matrix 21 21 false);
      ("21dark", Array.make_matrix 21 21 true);
      ("ragged", [| [|true; false|]; [|true|] |]);
      ("rect", Array.make_matrix 3 5 true) ];
  Printf.printf "== add_border ==\n";
  let m3 = [| [|true; false; true|]; [|false; true; false|]; [|true; true; false|] |] in
  List.iter
    (fun border ->
      Printf.printf "border %d %s\n" border
        (exn (fun () ->
           let m = Q.add_border m3 border in
           Printf.sprintf "n=%d rows=%s" (Array.length m)
             (String.concat "/" (Array.to_list (Array.map (fun row -> bools (Array.to_list row)) m))))))
    [ 0; 1; 2; -1; -2; -10 ];
  Printf.printf "border empty %s ragged %s\n"
    (exn (fun () -> string_of_int (Array.length (Q.add_border [||] 1))))
    (exn (fun () ->
       let m = Q.add_border [| [|true; true|]; [|true|] |] 0 in
       String.concat "/" (Array.to_list (Array.map (fun row -> bools (Array.to_list row)) m))));
  Printf.printf "== escape_attribute ==\n";
  List.iter
    (fun s -> Printf.printf "esc %s -> %s\n" (hex s) (hex (Q.escape_attribute s)))
    [ ""; "plain"; "a&b\"c<d>e"; "'single'"; "\x00\xff&"; "&amp; already" ];
  Printf.printf "== render_svg ==\n";
  List.iter
    (fun (label, f) ->
      Printf.printf "svg %s %s\n" label
        (exn (fun () ->
           let s = f () in
           Printf.sprintf "len=%d hex=%s" (String.length s)
             (if String.length s < 400 then hex s else String.sub (hex s) 0 200 ^ "..."))))
    [ ("empty-default", fun () -> Q.render_svg "");
      ("A-border0", fun () -> Q.render_svg ~border:0 "A");
      ("A-border2", fun () -> Q.render_svg ~border:2 "A");
      ("A-neg-border", fun () -> Q.render_svg ~border:(-1) "A");
      ("A-colors", fun () -> Q.render_svg ~black_color:"#000\"&<>" ~white_color:"" "A");
      ("toolong", fun () -> Q.render_svg (String.make (max_bytes 40 + 1) 'A')) ];
  Printf.printf "== render_unicode_compact ==\n";
  List.iter
    (fun (label, f) ->
      Printf.printf "uni %s %s\n" label
        (exn (fun () ->
           let s = f () in
           let lines = String.split_on_char '\n' s in
           Printf.sprintf "len=%d lines=%d widths=%s hex=%s" (String.length s)
             (List.length lines)
             (ints (List.map String.length lines))
             (if String.length s < 300 then hex s else String.sub (hex s) 0 200 ^ "..."))))
    [ ("empty-default", fun () -> Q.render_unicode_compact "");
      ("A-border0", fun () -> Q.render_unicode_compact ~border:0 "A");
      ("A-border2", fun () -> Q.render_unicode_compact ~border:2 "A");
      ("A-neg-border", fun () -> Q.render_unicode_compact ~border:(-1) "A");
      ("toolong", fun () -> Q.render_unicode_compact (String.make (max_bytes 40 + 1) 'A')) ];
  Printf.printf "== encode matrix rows (empty, A) ==\n";
  List.iter
    (fun text ->
      let m = Q.encode text in
      Array.iteri (fun y row ->
        Printf.printf "row %s %d %s\n" (hex text) y (bools (Array.to_list row))) m)
    [ ""; "A" ]
