(* Differential oracle for the json crate (find/as_* face of
   lib/json.ml). *)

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

let rec canon = function
  | Json.Null -> "null"
  | Json.Bool b -> if b then "true" else "false"
  | Json.Number raw -> "num:" ^ esc raw
  | Json.String s -> "str:" ^ esc s
  | Json.Array items -> "[" ^ String.concat "," (List.map canon items) ^ "]"
  | Json.Object fields ->
      "{"
      ^ String.concat ","
          (List.map (fun (k, v) -> esc k ^ "=" ^ canon v) fields)
      ^ "}"

let opt_canon = function Some v -> canon v | None -> "-"

let sample_obj =
  Json.Object
    [
      ("a", Json.Number "1");
      ("b", Json.String "x");
      ("a", Json.Number "2");
      ("c", Json.Bool true);
    ]

let find_line tag key v =
  Printf.printf "%s find %s -> %s\n" tag (esc key) (opt_canon (Json.find key v))

let int_line tag raw =
  Printf.printf "%s as_int %s -> %s\n" tag (esc raw)
    (match Json.as_int (Json.Number raw) with
     | Some i -> string_of_int i
     | None -> "-")

let () =
  find_line "F0" "a" sample_obj;
  find_line "F1" "b" sample_obj;
  find_line "F2" "c" sample_obj;
  find_line "F3" "missing" sample_obj;
  find_line "F4" "a" (Json.String "x");
  find_line "F5" "" sample_obj;
  Printf.printf "G0 as_string -> %s\n"
    (match Json.as_string (Json.String "hi") with Some s -> esc s | None -> "-");
  Printf.printf "G1 as_string -> %s\n"
    (match Json.as_string (Json.Number "1") with Some s -> esc s | None -> "-");
  Printf.printf "G2 as_bool -> %s\n"
    (match Json.as_bool (Json.Bool false) with
     | Some b -> if b then "true" else "false"
     | None -> "-");
  Printf.printf "G3 as_array len -> %s\n"
    (match Json.as_array (Json.Array [ Json.Null; Json.Number "3.5" ]) with
     | Some items -> string_of_int (List.length items)
     | None -> "-");
  Printf.printf "G4 as_object len -> %s\n"
    (match Json.as_object sample_obj with
     | Some fields -> string_of_int (List.length fields)
     | None -> "-");
  List.iteri
    (fun i raw -> int_line (Printf.sprintf "I%02d" i) raw)
    [
      "0"; "-0"; "42"; "-17"; "3.0"; "3.5"; "1e3"; "1E+3"; "2.5e-1";
      "9007199254740991"; "9007199254740992"; "9007199254740993";
      "-9007199254740992"; "1e20"; "0.1"; "123456789012345678"; "abc"; "";
      "1."; ".5"; "-.5"; "1e"; "007"; "5e-324"; "1e999"; "-"; "4.0e2";
      "9007199254740991.0"; "0.30000000000000004";
    ]

(* AD7 expansion: as_float bits (exact rounding, OCaml
   float_of_string grammar) and as_int boundaries. *)
let bits_line tag raw =
  Printf.printf "%s as_float %s -> %s\n" tag (esc raw)
    (match Json.as_float (Json.Number raw) with
     | Some f -> Printf.sprintf "%016Lx" (Int64.bits_of_float f)
     | None -> "-")

let () =
  bits_line "B000" "0";
  bits_line "B001" "-0";
  bits_line "B002" "0.0";
  bits_line "B003" "-0.0";
  bits_line "B004" "1";
  bits_line "B005" "-1";
  bits_line "B006" "+1";
  bits_line "B007" "+.5";
  bits_line "B008" ".5";
  bits_line "B009" "5.";
  bits_line "B010" "1.";
  bits_line "B011" "0.1";
  bits_line "B012" "0.2";
  bits_line "B013" "0.3";
  bits_line "B014" "0.30000000000000004";
  bits_line "B015" "0.7";
  bits_line "B016" "1e308";
  bits_line "B017" "1.7976931348623157e308";
  bits_line "B018" "1.7976931348623158e308";
  bits_line "B019" "1.7976931348623159e308";
  bits_line "B020" "2.2250738585072014e-308";
  bits_line "B021" "2.225073858507201e-308";
  bits_line "B022" "2.2250738585072009e-308";
  bits_line "B023" "5e-324";
  bits_line "B024" "4.9406564584124654e-324";
  bits_line "B025" "2.4703282292062327e-324";
  bits_line "B026" "2.4703282292062328e-324";
  bits_line "B027" "1e-323";
  bits_line "B028" "1e-320";
  bits_line "B029" "1e-310";
  bits_line "B030" "1e-308";
  bits_line "B031" "123456789.123456789";
  bits_line "B032" "9007199254740993";
  bits_line "B033" "18446744073709551615";
  bits_line "B034" "18446744073709551616";
  bits_line "B035" "18446744073709551617";
  bits_line "B036" "1e22";
  bits_line "B037" "1e23";
  bits_line "B038" "123.456e7";
  bits_line "B039" "3.141592653589793";
  bits_line "B040" "2.718281828459045";
  bits_line "B041" "0.123456789012345678901234567890";
  bits_line "B042" "9999999999999999999999999999";
  bits_line "B043" "1.0000000000000002";
  bits_line "B044" "4503599627370496.5";
  bits_line "B045" "4503599627370497.5";
  bits_line "B046" "9007199254740992.5";
  bits_line "B047" "1e15";
  bits_line "B048" "1e16";
  bits_line "B049" "1e100";
  bits_line "B050" "1e-100";
  bits_line "B051" "12345678901234567890.5";
  bits_line "B052" "0.5";
  bits_line "B053" "2.5";
  bits_line "B054" "-2.5";
  bits_line "B055" "6.02e23";
  bits_line "B056" "1.6e-19";
  bits_line "B057" "9.1093837015e-31";
  bits_line "B058" "2.99792458e8";
  bits_line "B059" "1e999";
  bits_line "B060" "-1e999";
  bits_line "B061" "1e-999";
  bits_line "B062" "-1e-999";
  bits_line "B063" "0e999";
  bits_line "B064" "0e-999";
  bits_line "B065" "-0e10";
  bits_line "B066" "inf";
  bits_line "B067" "-inf";
  bits_line "B068" "+inf";
  bits_line "B069" "infinity";
  bits_line "B070" "Infinity";
  bits_line "B071" "INF";
  bits_line "B072" "nan";
  bits_line "B073" "-nan";
  bits_line "B074" "+nan";
  bits_line "B075" "NaN";
  bits_line "B076" "1_000";
  bits_line "B077" "1_000.5";
  bits_line "B078" "1_.5";
  bits_line "B079" "1._5";
  bits_line "B080" "1e1_0";
  bits_line "B081" "1_e10";
  bits_line "B082" "_1";
  bits_line "B083" "1_";
  bits_line "B084" "0x10";
  bits_line "B085" "0x1p4";
  bits_line "B086" "0x1.8p1";
  bits_line "B087" "0x1.8";
  bits_line "B088" "0x1p-2";
  bits_line "B089" "-0x1p4";
  bits_line "B090" "0X1P4";
  bits_line "B091" "0x1.fffffffffffffp1023";
  bits_line "B092" "0x1p1024";
  bits_line "B093" "0x1p-1074";
  bits_line "B094" "0x1p-1075";
  bits_line "B095" " 1";
  bits_line "B096" "1 ";
  bits_line "B097" "1e+";
  bits_line "B098" "1e+-";
  bits_line "B099" "1e-+";
  bits_line "B100" "1e++5";
  bits_line "B101" "--1";
  bits_line "B102" "++1";
  bits_line "B103" "0.000001";
  bits_line "B104" "100000000000000000000";
  bits_line "B105" "123.0e-2";
  bits_line "B106" "5e-3240";
  bits_line "B107" "17976931348623157e292";
  bits_line "B108" "22250738585072014e-324";
  bits_line "B109" "_.5";
  bits_line "B110" "._5";
  bits_line "B111" "1e_5";
  bits_line "B112" "1e+_5";
  bits_line "B113" "1e-_5";
  bits_line "B114" "+_1";
  bits_line "B115" "-_1";
  bits_line "B116" "0x_1p4";
  bits_line "B117" "0x1_p4";
  bits_line "B118" "0x1p_4";
  bits_line "B119" "1__2";
  bits_line "B120" "  +1.5";
  bits_line "B121" "\t\n1";
  bits_line "B122" "infinit";
  bits_line "B123" "infinityy";
  bits_line "B124" "nan(1)";
  bits_line "B125" "nan()";
  bits_line "B126" "nan(abc)";
  bits_line "B127" "-nan(2)";
  bits_line "B128" "nan(0x1)";
  bits_line "B129" "0x";
  bits_line "B130" "0x.";
  bits_line "B131" "0x.p4";
  bits_line "B132" "0x1p";
  bits_line "B133" "0x1p+";
  bits_line "B134" "0xg";
  bits_line "B135" ".e5";
  bits_line "B136" "1e5.5";
  bits_line "B137" "0b101";
  bits_line "B138" "_inf";
  bits_line "B139" "i_nf";
  bits_line "B140" "0_x1p4";
  bits_line "B141" "infinity_";
  bits_line "B142" "2.2250738585072011360574047118742383479729787133296375858142402340625e-308";
  bits_line "B143" "1.00000000000000011102230246251565404236316680908203125";
  bits_line "B144" "0.17976931348623157e309";
  bits_line "B145" "179769313486231580793728971405303415079934132710037826936173778980444968292764750946649017977587207096330286416692887910946555547851940402630657488671505820681908902000708383676273854845817711531764475730270069855571366959622842914819860834936475292719074168444365510704342711559699508930657470668549465499273819148482860753404567342547365510607004539254070777163121257020385430332402127753479097555181946245825254589948272149098210601486984079561264496007304439241469332482457856300654116750505632631879583241332453032640213263497282623364127612039802643329321336290586623521558161434475746796762814941837790097076653497449792e292";
  int_line "I29" "1e15";
  int_line "I30" "-1e15";
  int_line "I31" "9007199254740990";
  int_line "I32" "-9007199254740991";
  int_line "I33" "4503599627370496";
  int_line "I34" "4503599627370496.5";
  int_line "I35" "2.0";
  int_line "I36" "-2.0";
  int_line "I37" "0.5e1";
  int_line "I38" "1e-3";
  int_line "I39" "1234567890123456";
  int_line "I40" "12345678901234567";
  int_line "I41" "inf";
  int_line "I42" "-inf";
  int_line "I43" "nan";
  int_line "I44" "0x10";
  int_line "I45" "0x1p10";
  int_line "I46" "1_000";
  int_line "I47" "+42";
  int_line "I48" " 42";
  int_line "I49" "42 ";
  int_line "I50" "4.2e1";
  int_line "I51" "420e-1";
  int_line "I52" "-0.0";
  int_line "I53" "1e100";
  int_line "I54" "-1e100";
  int_line "I55" "9007199254740991.5";
  int_line "I56" "9007199254740992.0";
  int_line "I57" "5e-324";
  int_line "I58" "2.5e-1";
  int_line "I59" "1000000000000000.5";
  int_line "I60" "999999999999999.9";
  Printf.printf "B900 as_float str -> %s\n"
    (match Json.as_float (Json.String "1.5") with Some _ -> "some" | None -> "-");
  Printf.printf "B901 as_int bool -> %s\n"
    (match Json.as_int (Json.Bool true) with Some _ -> "some" | None -> "-");
  Printf.printf "B902 as_float null -> %s\n"
    (match Json.as_float Json.Null with Some _ -> "some" | None -> "-");
  Printf.printf "B903 as_int arr -> %s\n"
    (match Json.as_int (Json.Array []) with Some _ -> "some" | None -> "-")
