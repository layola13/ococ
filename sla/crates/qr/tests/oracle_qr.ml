(* Oracle for the qr differential: runs the REAL lib/qr.ml and
   prints the same canonical trace as the SLA harness. QR_SEG
   selects one segment (1 internals, 2 small, 3 renders+custom,
   4/5 medium a/b, 6 tail head, 7-10 tail vmax ranges + rest);
   unset/0 runs the whole trace. Segments 1..10 concatenated
   equal the whole trace byte-for-byte (P2 face 2). *)

let grid_canon label modules =
  let size = Array.length modules in
  Printf.printf "E %s size=%d\n" label size;
  Array.iter
    (fun row ->
      Array.iter (fun dark -> print_char (if dark then '#' else '.')) row;
      print_newline ())
    modules

let fnv_step h byte = ((h lxor byte) * 16777619) land 0xffffffff

let grid_digest label modules =
  let size = Array.length modules in
  let h = ref 2166136261 in
  let dark = ref 0 in
  Array.iter
    (Array.iter (fun cell ->
         if cell then incr dark;
         h := fnv_step !h (if cell then 1 else 0)))
    modules;
  Printf.printf "D %s size=%d dark=%d fnv=%d\n" label size !dark !h

let encode_step label text =
  match (try Ok (Qr.encode text) with Invalid_argument msg -> Error msg) with
  | Ok modules -> grid_canon label modules
  | Error msg -> Printf.printf "E %s err=%s\n" label msg

let encode_digest label text =
  match (try Ok (Qr.encode text) with Invalid_argument msg -> Error msg) with
  | Ok modules -> grid_digest label modules
  | Error msg -> Printf.printf "D %s err=%s\n" label msg

let border_step label text border =
  match
    (try Ok (Qr.add_border (Qr.encode text) border)
     with Invalid_argument msg -> Error msg)
  with
  | Ok modules -> grid_canon label modules
  | Error msg -> Printf.printf "E %s err=%s\n" label msg

let svg_step label text border black white =
  match
    (try Ok (Qr.render_svg ~border ~black_color:black ~white_color:white text)
     with Invalid_argument msg -> Error msg)
  with
  | Ok svg -> Printf.printf "V %s %s\n" label svg
  | Error msg -> Printf.printf "V %s err=%s\n" label msg

let unicode_step label text border =
  match
    (try Ok (Qr.render_unicode_compact ~border text)
     with Invalid_argument msg -> Error msg)
  with
  | Ok rendered -> Printf.printf "U %s\n%s\n" label rendered
  | Error msg -> Printf.printf "U %s err=%s\n" label msg

let repeat c n = String.make n c
let all_bytes = String.init 256 Char.chr
let all_bytes_rev = String.init 256 (fun i -> Char.chr (255 - i))
let seq37 n = String.init n (fun i -> Char.chr ((i * 37 + 11) land 255))
let quad n = String.init n (fun i -> Char.chr (65 + ((i * i + i) mod 26)))
let alt n = String.init n (fun i -> if i mod 2 = 0 then '\xaa' else '\x55')

let list_str = function
  | [] -> "-"
  | xs -> String.concat "," (List.map string_of_int xs)

let hex_str xs =
  String.concat "" (List.map (Printf.sprintf "%02x") xs)

let bytes_digest label s =
  let h = ref 2166136261 in
  String.iter (fun c -> h := fnv_step !h (Char.code c)) s;
  Printf.printf "X %s len=%d fnv=%d\n" label (String.length s) !h

let ints_digest label xs =
  let h = ref 2166136261 in
  List.iter (fun v -> h := fnv_step !h v) xs;
  Printf.printf "X %s len=%d fnv=%d\n" label (List.length xs) !h

(* ---- internals ---- *)

let internals_tables () =
  for v = 1 to 40 do
    Printf.printf "T v=%d raw=%d cap=%d ecc=%d blocks=%d align=%s\n" v
      (Qr.raw_modules v) (Qr.data_capacity v) Qr.ecc_per_block.(v - 1)
      Qr.blocks.(v - 1)
      (list_str (Qr.alignment_positions v (v * 4 + 17)))
  done

let internals_masks () =
  for m = 0 to 7 do
    for y = 0 to 17 do
      Printf.printf "M mask=%d y=%d " m y;
      for x = 0 to 17 do
        print_char (if Qr.masks.(m) x y then '#' else '.')
      done;
      print_newline ()
    done
  done

let internals_bch () =
  for m = 0 to 7 do
    Printf.printf "B format-%d %d\n" m (Qr.bch ((1 lsl 3) lor m) 10 0x537)
  done;
  for v = 0 to 40 do
    Printf.printf "B version-%d %d\n" v (Qr.bch v 12 0x1f25)
  done;
  List.iter
    (fun (d, deg, g) -> Printf.printf "B generic-%d-%d-%d %d\n" d deg g (Qr.bch d deg g))
    [ (0, 10, 0x537); (1, 1, 1); (255, 8, 0x11d); (31, 10, 0x537);
      (40, 12, 0x1f25); (12345, 12, 0x1f25) ]

let internals_multiply () =
  for x = 0 to 255 do
    let h = ref 2166136261 in
    for y = 0 to 255 do
      h := fnv_step !h (Qr.multiply x y)
    done;
    Printf.printf "X mul-%d len=256 fnv=%d\n" x !h
  done

let internals_rs () =
  List.iter
    (fun deg ->
      Printf.printf "R divisor-%d %s\n" deg
        (list_str (Array.to_list (Qr.reed_solomon_divisor deg))))
    [ 1; 2; 3; 7; 10; 15; 18; 20; 22; 24; 26; 28; 30 ];
  let datas =
    [ ("zero", [ 0 ]); ("ff", [ 255 ]); ("seq16", List.init 16 (fun i -> i));
      ("pads", List.init 20 (fun i -> if i mod 2 = 0 then 0xec else 0x11));
      ("seq37", List.init 50 (fun i -> (i * 37 + 11) land 255)) ]
  in
  List.iter
    (fun (label, data) ->
      List.iter
        (fun deg ->
          Printf.printf "R rem-%s-%d %s\n" label deg
            (list_str
               (Array.to_list
                  (Qr.reed_solomon_remainder data (Qr.reed_solomon_divisor deg)))))
        [ 7; 18; 30 ])
    datas

let internals_escape () =
  bytes_digest "escape-all" (Qr.escape_attribute all_bytes);
  bytes_digest "escape-rev" (Qr.escape_attribute all_bytes_rev);
  bytes_digest "escape-empty" (Qr.escape_attribute "");
  bytes_digest "escape-repeat"
    (Qr.escape_attribute (String.concat "" (List.init 50 (fun _ -> "&\"<>"))));
  bytes_digest "escape-plain" (Qr.escape_attribute "rgb(1,2,3) #fff")

let spec_line spec = Array.init (String.length spec) (fun i -> spec.[i] = '#')

let internals_line_penalty () =
  List.iter
    (fun spec ->
      Printf.printf "P line-%s %d\n" spec (Qr.line_penalty (spec_line spec)))
    [ ""; "#"; "."; "#####"; "....."; "######"; "..........";
      "#####################"; ".....................";
      "#.#.#.#.#.#.#.#.#.#.#"; ".#.#.#.#.#.#.#.#.#.#.";
      "....#.#.###.#.#...."; "....#.#.###.#.#....#";
      "#....#.#.###.#.#...."; "##########..........";
      ".....#####.....#####"; "##..##..##..##..##..";
      "....####....####...."; "#.###.#.###.#.###.#";
      "....................#"; "#...................." ]

let pattern_grid kind size =
  Array.init size (fun y ->
      Array.init size (fun x ->
          match kind with
          | 0 -> true
          | 1 -> false
          | 2 -> (x + y) mod 2 = 0
          | 3 -> y mod 2 = 0
          | 4 -> x mod 3 = 0
          | 5 -> x < size / 2
          | 6 -> x = 0 || y = 0 || x = size - 1 || y = size - 1
          | _ ->
              let pat = [| false; false; false; false; true; false; true;
                           true; true; false; true |] in
              pat.(x mod 11)))

let internals_penalty () =
  for kind = 0 to 7 do
    List.iter
      (fun size ->
        Printf.printf "P grid-%d-%d %d\n" kind size
          (Qr.penalty (pattern_grid kind size)))
      [ 21; 25 ]
  done

let internals_codewords () =
  List.iter
    (fun (label, text, v) ->
      Printf.printf "C %s v=%d %s\n" label v (hex_str (Qr.data_codewords text v)))
    [ ("empty", "", 1); ("a", "A", 1); ("hello", "HELLO WORLD", 1);
      ("a16", repeat 'a' 16, 1); ("a17", repeat 'a' 17, 1);
      ("a32", repeat 'a' 32, 2); ("abc-v10", "abc", 10);
      ("b140", repeat 'b' 140, 7); ("c230", repeat 'c' 230, 9);
      ("c231", repeat 'c' 231, 10); ("seq100", seq37 100, 8);
      ("all256", all_bytes, 11); ("x-v40", "x", 40) ];
  List.iter
    (fun (label, text, v) ->
      ints_digest
        (Printf.sprintf "ec-%s-v%d" label v)
        (Qr.add_error_correction (Qr.data_codewords text v) v))
    [ ("a", "A", 1); ("a32", repeat 'a' 32, 2); ("a134", repeat 'a' 134, 6);
      ("b140", repeat 'b' 140, 7); ("c230", repeat 'c' 230, 9);
      ("c231", repeat 'c' 231, 10) ]

let funcpattern_step v =
  let size = v * 4 + 17 in
  let modules = Array.make_matrix size size false in
  let reserved = Array.make_matrix size size false in
  Qr.draw_function_patterns v size (fun x y dark ->
      modules.(y).(x) <- dark;
      reserved.(y).(x) <- true);
  let h = ref 2166136261 in
  let dark = ref 0 in
  Array.iter
    (Array.iter (fun cell ->
         if cell then incr dark;
         h := fnv_step !h (if cell then 1 else 0)))
    modules;
  Array.iter
    (Array.iter (fun cell -> h := fnv_step !h (if cell then 1 else 0)))
    reserved;
  Printf.printf "D func-v%d size=%d dark=%d fnv=%d\n" v size !dark !h

(* ---- encodes ---- *)

let vmax =
  [| 17; 32; 53; 78; 106; 134; 154; 192; 230; 271; 321; 367; 425; 458; 520;
     586; 644; 718; 792; 858; 929; 1003; 1091; 1171; 1273; 1367; 1465; 1528;
     1628; 1732; 1840; 1952; 2068; 2188; 2303; 2431; 2563; 2699; 2809; 2953 |]

let encodes_small () =
  encode_step "empty" "";
  encode_step "a" "A";
  encode_step "hello" "HELLO WORLD";
  encode_step "url" "https://example.com/path?q=1&x=2";
  encode_step "utf8" "h\xc3\xa9llo w\xc3\xb6rld \xe2\x9c\x93";
  encode_step "v1-max" (repeat 'a' 17);
  encode_step "v2-min" (repeat 'a' 18);
  encode_step "digits" "0123456789012345678901234567890123456789";
  encode_step "mixed-case" "The Quick Brown Fox Jumps Over 13 Lazy Dogs!";
  (* one winner per mask 1..7 (mask 0 is "empty" above) *)
  encode_step "mask1" (seq37 8);
  encode_step "mask2" (repeat 'a' 2);
  encode_step "mask3" (seq37 2);
  encode_step "mask4" (quad 10);
  encode_step "mask5" (seq37 16);
  encode_step "mask6" (quad 2);
  encode_step "mask7" (repeat '0' 2);
  List.iter
    (fun b -> encode_step (Printf.sprintf "byte-%d" b) (String.make 1 (Char.chr b)))
    [ 0; 9; 10; 13; 32; 34; 92; 127; 128; 255 ];
  encode_step "spaces" (repeat ' ' 50);
  encode_step "newlines" "line1\nline2\r\nline3\ttab";
  encode_step "quotes" "\"'\\<>&";
  encode_step "emoji" (String.concat "" (List.init 10 (fun _ -> "\xf0\x9f\x98\x80")));
  encode_step "invalid-utf8" "\xff\xfe\xfd\x80\x81abc"

let renders () =
  border_step "border-0" "A" 0;
  border_step "border-1" "A" 1;
  border_step "border-4" "HELLO" 4;
  border_step "border-2" "HELLO" 2;
  border_step "border-3" "" 3;
  border_step "border-8" "A" 8;
  border_step "border-neg1" "A" (-1);
  border_step "border-neg9" "A" (-9);
  border_step "border-neg10" "A" (-10);
  border_step "border-neg11" "A" (-11);
  border_step "border-neg100" "A" (-100);
  svg_step "svg-default" "A" 1 "black" "white";
  (match (try Ok (Qr.render_svg "A") with Invalid_argument m -> Error m) with
   | Ok svg -> Printf.printf "V svg-true-default %s\n" svg
   | Error m -> Printf.printf "V svg-true-default err=%s\n" m);
  svg_step "svg-border0" "HELLO" 0 "black" "white";
  svg_step "svg-colors" "x" 2 "#111" "#eee";
  svg_step "svg-escape" "x" 1 "a&\"<b>" "w&\"<>";
  svg_step "svg-empty-text" "" 1 "black" "white";
  svg_step "svg-empty-colors" "A" 1 "" "";
  svg_step "svg-border3" "A" 3 "red" "blue";
  svg_step "svg-neg1" "A" (-1) "black" "white";
  svg_step "svg-neg10" "A" (-10) "black" "white";
  svg_step "svg-neg11" "A" (-11) "black" "white";
  svg_step "svg-ctrl-colors" "A" 1 "a\tb" "c\nd";
  svg_step "svg-utf8-colors" "A" 1 "\xc3\xa9\xe2\x9c\x93" "\xf0\x9f\x98\x80";
  svg_step "svg-long-color" "A" 0 (repeat 'k' 200) (repeat 'w' 200);
  unicode_step "uni-default" "A" 1;
  (match
     (try Ok (Qr.render_unicode_compact "A") with Invalid_argument m -> Error m)
   with
   | Ok s -> Printf.printf "U uni-true-default\n%s\n" s
   | Error m -> Printf.printf "U uni-true-default err=%s\n" m);
  unicode_step "uni-border0" "HELLO" 0;
  unicode_step "uni-border2" "https://x.example" 2;
  unicode_step "uni-empty" "" 1;
  unicode_step "uni-border3" "A" 3;
  unicode_step "uni-border5" "A" 5;
  unicode_step "uni-neg1" "A" (-1);
  unicode_step "uni-neg9" "A" (-9);
  unicode_step "uni-neg10" "A" (-10);
  unicode_step "uni-neg11" "A" (-11)

let custom_borders () =
  let step label spec border =
    let rows =
      if spec = "" then [||]
      else
        Array.of_list
          (List.map spec_line (String.split_on_char '/' spec))
    in
    match
      (try Ok (Qr.add_border rows border) with Invalid_argument m -> Error m)
    with
    | Ok modules -> grid_canon label modules
    | Error m -> Printf.printf "E %s err=%s\n" label m
  in
  step "custom-empty-0" "" 0;
  step "custom-empty-1" "" 1;
  step "custom-empty-3" "" 3;
  step "custom-empty-neg1" "" (-1);
  step "custom-1-dark" "#" 0;
  step "custom-1-dark-b2" "#" 2;
  step "custom-1-light" "." 1;
  step "custom-2-checker" "#./.#" 1;
  step "custom-2-checker-neg1" "#./.#" (-1);
  step "custom-2-checker-neg2" "#./.#" (-2);
  step "custom-3-ring" "###/#.#/###" 0;
  step "custom-3-ring-neg1" "###/#.#/###" (-1);
  step "custom-3-ring-neg2" "###/#.#/###" (-2);
  step "custom-5" "#####/#...#/#.#.#/#...#/#####" 2;
  step "custom-5-neg2" "#####/#...#/#.#.#/#...#/#####" (-2)

let encodes_medium_a () =
  encode_step "v7" (repeat 'b' 140);
  encode_step "v9-max" (repeat 'c' 230);
  encode_step "v10-min" (repeat 'c' 231);
  encode_step "zeros100" (repeat '\x00' 100);
  encode_step "ff100" (repeat '\xff' 100);
  encode_step "alt200" (alt 200);
  encode_step "seq37-200" (seq37 200);
  encode_step "quad200" (quad 200);
  encode_step "all256" all_bytes;
  encode_step "all256-rev" all_bytes_rev

let encodes_medium_b () =
  List.iter
    (fun n -> encode_digest (Printf.sprintf "len-%d" n) (repeat 'a' n))
    [ 0; 1; 15; 16; 17; 18; 31; 32; 33; 52; 53; 54; 77; 78; 79; 105; 106;
      107; 133; 134; 135; 153; 154; 155; 191; 192; 193; 229; 230; 231; 270;
      271; 272 ];
  for v = 2 to 12 do
    if v <> 9 then
      encode_step (Printf.sprintf "vmax-%d" v) (repeat 'a' vmax.(v - 1))
  done;
  for v = 2 to 12 do
    encode_digest (Printf.sprintf "vmin-%d" v) (repeat 'a' (vmax.(v - 2) + 1))
  done;
  svg_step "svg-v7" (repeat 'b' 140) 1 "black" "white";
  svg_step "svg-allbytes-color" "A" 1 all_bytes "&\"<>";
  unicode_step "uni-v7" (repeat 'b' 140) 0;
  border_step "border-20" "A" 20

let encodes_tail_a () =
  encode_step "mid-500" (repeat 'd' 500);
  encode_step "mid-1000" (repeat 'e' 1000);
  encode_step "v40-max" (repeat 'f' 2953);
  encode_step "too-long" (repeat 'f' 2954)

let tail_vmax lo hi =
  for v = lo to hi do
    encode_step (Printf.sprintf "vmax-%d" v) (repeat 'a' vmax.(v - 1))
  done

let tail_rest () =
  for v = 13 to 40 do
    encode_digest (Printf.sprintf "vmin-%d" v) (repeat 'a' (vmax.(v - 2) + 1))
  done;
  funcpattern_step 32;
  funcpattern_step 40;
  encode_step "too-long-3000" (repeat 'f' 3000);
  encode_step "too-long-10000" (repeat 'f' 10000);
  svg_step "svg-err" (repeat 'f' 2954) 1 "black" "white";
  unicode_step "uni-err" (repeat 'f' 2954) 1;
  border_step "border-err" (repeat 'f' 3000) 1

let () =
  let seg =
    match Sys.getenv_opt "QR_SEG" with
    | Some s -> (try int_of_string s with _ -> 0)
    | None -> 0
  in
  if seg = 0 || seg = 1 then begin
    internals_tables ();
    internals_masks ();
    internals_bch ();
    internals_multiply ();
    internals_rs ();
    internals_escape ();
    internals_line_penalty ();
    internals_penalty ();
    internals_codewords ();
    List.iter funcpattern_step [ 1; 2; 6; 7; 10 ]
  end;
  if seg = 0 || seg = 2 then encodes_small ();
  if seg = 0 || seg = 3 then begin renders (); custom_borders () end;
  if seg = 0 || seg = 4 then encodes_medium_a ();
  if seg = 0 || seg = 5 then encodes_medium_b ();
  if seg = 0 || seg = 6 then encodes_tail_a ();
  if seg = 0 || seg = 7 then tail_vmax 13 20;
  if seg = 0 || seg = 8 then tail_vmax 21 28;
  if seg = 0 || seg = 9 then tail_vmax 29 36;
  if seg = 0 || seg = 10 then begin tail_vmax 37 39; tail_rest () end;
  if seg = 0 || seg = 10 then print_endline "END"
