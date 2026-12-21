(* Differential oracle for the message crate (Message.json
   values). The runner extracts the json type verbatim from
   lib/message.ml into a Message module. *)

let esc s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
      let b = Char.code c in
      if b >= 32 && b <= 126 && b <> 92 then Buffer.add_char buf c
      else if b = 92 then Buffer.add_string buf "\\\\"
      else Printf.bprintf buf "\\x%02x" b)
    s;
  Buffer.contents buf

(* NaN sign/payload is unobservable in SLA (GAPS.md G6): both
   sides canonicalize NaN to 0x7ff8000000000000. Every non-NaN
   value is compared by exact bits. *)
let hexbits f =
  if f <> f then "7ff8000000000000"
  else Printf.sprintf "%016Lx" (Int64.bits_of_float f)

let rec json_canon (j : Message.json) =
  match j with
  | Message.Null -> "null"
  | Message.Bool b -> if b then "true" else "false"
  | Message.Int v -> string_of_int v
  | Message.Float f -> "F" ^ hexbits f
  | Message.String s -> "S" ^ esc s
  | Message.Array items ->
      "[" ^ String.concat "," (List.map json_canon items) ^ "]"
  | Message.Object fields ->
      "{"
      ^ String.concat ","
          (List.map (fun (k, v) -> esc k ^ ":" ^ json_canon v) fields)
      ^ "}"

(* P1 expansion: constructor tags, json_float_value mirror
   (Float payload, 0.0 for every other variant, as in
   message.sla), int/float boundaries, raw bit-pattern
   round trips, all-byte strings/keys, nesting/wide/mixed
   shapes. Every line is mirrored by message_harness.sla. *)
let tag (j : Message.json) =
  match j with
  | Message.Null -> "null"
  | Message.Bool _ -> "bool"
  | Message.Int _ -> "int"
  | Message.Float _ -> "float"
  | Message.String _ -> "string"
  | Message.Array _ -> "array"
  | Message.Object _ -> "object"

let float_value (j : Message.json) =
  match j with Message.Float f -> f | _ -> 0.0

let raw_bits sign biased frac =
  Int64.logor
    (Int64.shift_left (Int64.of_int sign) 63)
    (Int64.logor
       (Int64.shift_left (Int64.of_int biased) 52)
       (Int64.of_int frac))

let byte_string b = String.make 1 (Char.chr b)

let repeat_string s n =
  let buf = Buffer.create (String.length s * n) in
  for _ = 1 to n do
    Buffer.add_string buf s
  done;
  Buffer.contents buf

let () =
  let vals : Message.json list =
    [
      Message.Null;
      Message.Bool true;
      Message.Bool false;
      Message.Int 0;
      Message.Int (-1);
      Message.Int max_int;
      Message.Int min_int;
      Message.Float 2.25;
      Message.Float (-0.0);
      Message.Float infinity;
      Message.Float (0.0 /. 0.0);
      Message.String "";
      Message.String "a\"b\\c";
      Message.String "\xc3\xa9";
      Message.String "a\000b";
      Message.Array [];
      Message.Array
        [ Message.Int 1; Message.String "x"; Message.Array [ Message.Bool true ] ];
      Message.Object [];
      Message.Object
        [ ("b", Message.Int 2); ("a", Message.Int 1); ("c", Message.Null) ];
      Message.Object
        [
          ( "nested",
            Message.Object [ ("x", Message.Array [ Message.Float 0.5 ]) ] );
        ];
      Message.String "a\nb\tc";
    ]
  in
  List.iteri (fun i v -> Printf.printf "V%d %s\n" i (json_canon v)) vals;
  List.iteri
    (fun k f -> Printf.printf "W%d bits=%s\n" k (hexbits f))
    [ 2.25; -61.0; 0.1 ];
  (* I: int boundaries (63-bit OCaml int edges) + sequence *)
  let ints =
    [
      2; -2; 3; -3; 127; 128; 255; 256; -128; -129; 32767; 32768;
      -32768; -32769; 65535; 65536; (1 lsl 30) - 1; 1 lsl 30;
      (1 lsl 30) + 1; -((1 lsl 30) - 1); -(1 lsl 30);
      (1 lsl 31) - 1; 1 lsl 31; -((1 lsl 31) - 1); -(1 lsl 31);
      (1 lsl 32) - 1; 1 lsl 32; -(1 lsl 32);
      (1 lsl 52) - 1; 1 lsl 52; (1 lsl 52) + 1; -(1 lsl 52);
      (1 lsl 61) - 1; 1 lsl 61; -(1 lsl 61);
      max_int; min_int;
      max_int - 1; max_int - 2; min_int + 1; min_int + 2;
      1000000007; -1000000007; 123456789012345; -123456789012345;
    ]
  in
  List.iteri
    (fun k v -> Printf.printf "I%d %s\n" k (json_canon (Message.Int v)))
    ints;
  for i = -25 to 25 do
    Printf.printf "Iq%d %s\n" (i + 25)
      (json_canon (Message.Int ((i * i) - (3 * i) + 7)))
  done;
  (* F: float boundaries, arithmetic sequences, powers of two *)
  let floats =
    [
      0.0; -0.0; 1.0; -1.0; 0.5; -0.5; 1.5; 3.141592653589793;
      -3.141592653589793; 2.718281828459045; 1.0 /. 3.0; 2.0 /. 3.0;
      10.0 /. 3.0; sqrt 2.0; 1e6; 1e15; 1e16; 9007199254740992.0;
      9007199254740993.0; 1e100; 1e308; -1e308; max_float; -. max_float;
      min_float; -. min_float; epsilon_float; 1e-100; 1e-300; 1e-308;
      5e-324; -5e-324; 1e-323; 2.2250738585072014e-308;
      123456.789; -987.654321; 0.1; 0.2; 0.3; 0.1 +. 0.2;
      infinity; neg_infinity; nan; -1.0 /. 0.0; 1.0 /. -0.0;
    ]
  in
  List.iteri
    (fun k f ->
      Printf.printf "F%d %s val=%s\n" k
        (json_canon (Message.Float f))
        (hexbits (float_value (Message.Float f))))
    floats;
  for i = -20 to 20 do
    Printf.printf "Fq%d %s\n" (i + 20)
      (json_canon (Message.Float (float_of_int i *. 0.1)))
  done;
  for i = 1 to 20 do
    Printf.printf "Fr%d %s %s\n" i
      (json_canon (Message.Float (1.0 /. float_of_int i)))
      (json_canon (Message.Float (-1.0 /. float_of_int i)))
  done;
  let p = ref 1.0 in
  for k = 0 to 20 do
    Printf.printf "Fp%d %s\n" k (json_canon (Message.Float !p));
    p := !p *. 2.0
  done;
  let p = ref 1.0 in
  for k = 0 to 20 do
    Printf.printf "Fn%d %s\n" k (json_canon (Message.Float !p));
    p := !p /. 2.0
  done;
  (* R: raw bit patterns -> Float -> value bits (NaN payloads
     canonicalize on both sides, G6) *)
  let raws =
    [
      (0, 0, 0); (1, 0, 0); (0, 0, 1); (1, 0, 1); (0, 0, 2);
      (0, 0, 12345); (0, 1, 0); (1, 1, 0); (0, 1, 1);
      (0, 1023, 0); (1, 1023, 0); (0, 1023, 1);
      (0, 1024, 0); (0, 2046, 0); (1, 2046, 0);
      (0, 2047, 0); (1, 2047, 0);
      (0, 2047, 1); (0, 2047, 2251799813685248);
      (1, 2047, 2251799813685248); (0, 2047, 4503599627370495);
      (0, 500, 987654321); (1, 1500, 123456789);
      (0, 1022, 4503599627370495); (1, 2, 4503599627370495);
    ]
  in
  List.iteri
    (fun k (sign, biased, frac) ->
      let f = Int64.float_of_bits (raw_bits sign biased frac) in
      Printf.printf "R%d %s val=%s\n" k
        (json_canon (Message.Float f))
        (hexbits (float_value (Message.Float f))))
    raws;
  (* S: every single byte as a string, escapes, UTF-8 shapes,
     invalid sequences, long/repeated strings *)
  for b = 0 to 255 do
    Printf.printf "S%d %s\n" b (json_canon (Message.String (byte_string b)))
  done;
  let strings =
    [
      "hello"; "hello world"; "  leading"; "trailing  "; "\r\n";
      "\x7f\x80\xff"; "\xc3\xa9\xc3\xa8"; "\xe4\xb8\xad\xe6\x96\x87";
      "\xf0\x9f\x98\x80"; "\xc0\x80"; "\xed\xa0\x80"; "\xf4\x90\x80\x80";
      "\xe4\xb8"; "\xf0\x9f\x98"; "a\xffb"; "\"quoted\"";
      "'single'"; "back\\slash\\\\"; "tab\tsep"; "null\x00inside\x00";
      repeat_string "a" 100; repeat_string "ab" 50;
      repeat_string "\xc3\xa9" 40; repeat_string "0123456789" 30;
      String.make 64 'x'; String.make 65 'y';
    ]
  in
  List.iteri
    (fun k s -> Printf.printf "Sx%d %s\n" k (json_canon (Message.String s)))
    strings;
  (* K: object keys: every 8th byte, empty/dup/escape keys *)
  for b = 0 to 31 do
    let key = byte_string (b * 8) in
    Printf.printf "K%d %s\n" b
      (json_canon (Message.Object [ (key, Message.Int b) ]))
  done;
  let key_objs =
    [
      Message.Object [ ("", Message.Int 1) ];
      Message.Object [ ("a", Message.Int 1); ("a", Message.Int 2) ];
      Message.Object
        [ ("a", Message.Int 1); ("a", Message.Int 1); ("a", Message.Int 1) ];
      Message.Object [ ("a\"b", Message.Bool true); ("c\\d", Message.Null) ];
      Message.Object [ ("\x00", Message.Int 0); ("\xff", Message.Int 255) ];
      Message.Object [ (repeat_string "k" 80, Message.String "v") ];
      Message.Object
        [ ("z", Message.Int 26); ("y", Message.Int 25); ("x", Message.Int 24) ];
      Message.Object
        [ ("10", Message.Int 10); ("2", Message.Int 2); ("1", Message.Int 1) ];
    ]
  in
  List.iteri
    (fun k v -> Printf.printf "Kx%d %s\n" k (json_canon v))
    key_objs;
  (* A: nesting depth, wide shapes, mixed generated shapes *)
  let deep_arr = ref (Message.Int 42) in
  for d = 0 to 30 do
    Printf.printf "Da%d %s\n" d (json_canon !deep_arr);
    deep_arr := Message.Array [ !deep_arr ]
  done;
  let deep_obj = ref (Message.String "leaf") in
  for d = 0 to 30 do
    Printf.printf "Do%d %s\n" d (json_canon !deep_obj);
    deep_obj := Message.Object [ ("n", !deep_obj) ]
  done;
  let wide_arr =
    Message.Array (List.init 50 (fun i -> Message.Int (i * i)))
  in
  Printf.printf "Wa %s\n" (json_canon wide_arr);
  let wide_obj =
    Message.Object
      (List.init 50 (fun i -> (Printf.sprintf "k%d" i, Message.Int i)))
  in
  Printf.printf "Wo %s\n" (json_canon wide_obj);
  for i = 0 to 40 do
    let v =
      Message.Object
        [
          ("i", Message.Int i);
          ("s", Message.String (Printf.sprintf "v%d" i));
          ( "a",
            Message.Array
              [ Message.Bool (i mod 2 = 0); Message.Float (float_of_int i /. 7.0);
                Message.Null ] );
          ("o", Message.Object [ ("x", Message.Int (-i)) ]);
        ]
    in
    Printf.printf "M%d %s\n" i (json_canon v)
  done;
  let mixed =
    [
      Message.Array [ Message.Array []; Message.Object []; Message.Array [ Message.Object [] ] ];
      Message.Object [ ("a", Message.Array []); ("b", Message.Object []) ];
      Message.Array [ Message.Null; Message.Null; Message.Null ];
      Message.Array [ Message.Bool true; Message.Bool false; Message.Bool true ];
      Message.Object
        [ ("arr", Message.Array [ Message.Object [ ("deep", Message.Array [ Message.Int 1 ]) ] ]) ];
      Message.Array
        (List.init 10 (fun i -> Message.Object [ ("i", Message.Int i) ]));
      Message.Object
        (List.init 10 (fun i ->
             (Printf.sprintf "f%d" i, Message.Array [ Message.Int i; Message.Int (-i) ])));
    ]
  in
  List.iteri
    (fun k v -> Printf.printf "Mx%d %s\n" k (json_canon v))
    mixed;
  (* T: tag + float_value for every constructor shape *)
  let tagged =
    [
      Message.Null; Message.Bool true; Message.Bool false;
      Message.Int 0; Message.Int max_int; Message.Float 0.0;
      Message.Float (-0.0); Message.Float nan; Message.String "";
      Message.String "x"; Message.Array []; Message.Array [ Message.Null ];
      Message.Object []; Message.Object [ ("a", Message.Float 1.5) ];
    ]
  in
  List.iteri
    (fun k v ->
      Printf.printf "T%d %s %s val=%s\n" k (tag v) (json_canon v)
        (hexbits (float_value v)))
    tagged
