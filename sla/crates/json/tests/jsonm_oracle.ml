(* Differential oracle for the JsonM parse/print face: prints
   the canonical lines jsonm_harness.sla prints, computed from
   lib/json.ml Json.parse / Json.to_string. Compiled with
   unix.cma + threads.cma (json.ml references Thread.yield). *)

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      let b = Char.code c in
      if b >= 32 && b <= 126 && b <> 92 then Buffer.add_char buf c
      else if b = 92 then Buffer.add_string buf "\\\\"
      else Buffer.add_string buf (Printf.sprintf "\\x%02x" b))
    s;
  Buffer.contents buf

let case_parse tag input =
  match Json.parse input with
  | Ok v -> Printf.printf "%s Ok(%s)\n" tag (esc (Json.to_string v))
  | Error _ -> Printf.printf "%s Err\n" tag

let nest n =
  String.make n '[' ^ String.make n ']'

let () =
  case_parse "P0" "null";
  case_parse "P1" "true";
  case_parse "P2" "false";
  case_parse "P3" "42";
  case_parse "P4" "-0.5e+10";
  case_parse "P5" "\"hello\"";
  case_parse "P6" "[1,2,3]";
  case_parse "P7" "{\"a\":1,\"b\":[true,null]}";
  case_parse "P8" "  {  \"a\" : 1 }  ";
  case_parse "P9" "";
  case_parse "P10" "   ";
  case_parse "P11" "01";
  case_parse "P12" "1.";
  case_parse "P13" ".5";
  case_parse "P14" "+1";
  case_parse "P15" "1e";
  case_parse "P16" "-";
  case_parse "P17" "1e-";
  case_parse "P18" "-0";
  case_parse "P19" "0.0e0";
  case_parse "P20" "tru";
  case_parse "P21" "truex";
  case_parse "P22" "nulL";
  case_parse "P23" "[1,2,]";
  case_parse "P24" "{\"a\":1,}";
  case_parse "P25" "// comment\n{\"a\":1}";
  case_parse "P26" "/* block */ [1, /* mid */ 2]";
  case_parse "P27" "/* unterminated [1]";
  case_parse "P28" "[1 // tail\n,2]";
  case_parse "P29" "{\"a\":1,\"b\":2,\"a\":3}";
  case_parse "P30" "{\"a\":1,\"a\":2,\"a\":3}";
  case_parse "P31" "\"a\\nb\\t\\\\\\\"\"";
  case_parse "P32" "\"\\u0041\\u00e9\\u4e2d\"";
  case_parse "P33" "\"\\ud83d\\ude00\"";
  case_parse "P34" "\"\\ud83dx\"";
  case_parse "P35" "\"\\ude00\"";
  case_parse "P36" "\"\\ud83d\\u0041\"";
  case_parse "P37" "\"bad\\xescape\"";
  case_parse "P38" "\"unterminated";
  case_parse "P39" "\"\\u00zz\"";
  case_parse "P40" "\"\\u041\"";
  case_parse "P41" "[1 2]";
  case_parse "P42" "{\"a\" 1}";
  case_parse "P43" "{a:1}";
  case_parse "P44" "[1,2";
  case_parse "P45" "{\"a\":1";
  case_parse "P46" "[]";
  case_parse "P47" "{}";
  case_parse "P48" "[[]]";
  case_parse "P49" "{\"\":{}}";
  case_parse "P50" "1 2";
  case_parse "P51" "[1]]";
  case_parse "P52" "\"\\b\\f\\r\\/\"";
  case_parse "P53" "\"\\u0001\\u001f\"";
  case_parse "P54" "[0.1,1e100,-123.456E-7]";
  case_parse "P55" "{\"x\":[{\"y\":[1,{\"z\":null}]}]}";
  case_parse "P56" "\xef\xbb\xbf{\"a\":1}";
  case_parse "P57" "[1,2] trailing";
  case_parse "P58" "/*a*/ /*b*/ true";
  case_parse "P59" "[,1]";
  case_parse "P60" "{,}";
  case_parse "P61" "\"tab\there\"";
  case_parse "P62" (nest 10);
  case_parse "P63" (nest 100);
  case_parse "P66" "{\"a\":[1,2,3],\"b\":{\"c\":[]},\"d\":[[[[]]]]}";
  case_parse "P67" "9007199254740993";
  case_parse "P68" "\"\\ud800\\udc00\"";
  case_parse "P69" "[true,false,null,\"s\",1.5,{},[]]";
  case_parse "P70" "{\"a\":1}/*tail*/"

(* AD7 expansion: parser/printer/equality boundaries. *)
let case_pretty tag input =
  match Json.parse input with
  | Ok v -> Printf.printf "%s Ok(%s)\n" tag (esc (Json.to_string_pretty v))
  | Error _ -> Printf.printf "%s Err\n" tag

let case_find tag input key =
  match Json.parse input with
  | Ok v ->
      Printf.printf "%s find=%s as=%s\n" tag
        (match Json.find key v with
         | Some x -> esc (Json.to_string x) | None -> "-")
        (match Json.as_string v with Some s -> esc s | None -> "-")
  | Error _ -> Printf.printf "%s Err\n" tag

let case_equal tag a b =
  match (Json.parse a, Json.parse b) with
  | Ok x, Ok y ->
      Printf.printf "%s equal=%s\n" tag
        (if Json.equal x y then "true" else "false")
  | _ -> Printf.printf "%s Err\n" tag

let nest_obj n =
  let buf = Buffer.create (n * 6) in
  for _ = 1 to n do Buffer.add_string buf "{\"a\":" done;
  Buffer.add_char buf '1';
  for _ = 1 to n do Buffer.add_char buf '}' done;
  Buffer.contents buf

let nest_mixed n =
  let buf = Buffer.create (n * 8) in
  for _ = 1 to n do Buffer.add_string buf "[{\"a\":" done;
  Buffer.add_char buf '1';
  for _ = 1 to n do Buffer.add_string buf "}]" done;
  Buffer.contents buf

(* AD12 expansion: structured parse error / error_to_string /
   syntax_error_string / parse_exn (GAPS G20). *)
let case_err tag input =
  match Json.parse input with
  | Ok v -> Printf.printf "%s Ok(%s)\n" tag (esc (Json.to_string v))
  | Error e ->
      Printf.printf "%s Err(%s|%d|%d|%d|%s|%s)\n" tag
        (esc e.Json.message) e.Json.offset e.Json.line e.Json.column
        (esc (Json.error_to_string e))
        (esc (Json.syntax_error_string input e))

let case_syn tag input offset =
  let e = { Json.message = "x"; offset; line = 1; column = 1 } in
  Printf.printf "%s %s\n" tag (esc (Json.syntax_error_string input e))

let case_ets tag message line column =
  let e = { Json.message; offset = 0; line; column } in
  Printf.printf "%s %s\n" tag (esc (Json.error_to_string e))

let case_exn tag input =
  match Json.parse_exn input with
  | v -> Printf.printf "%s Ok(%s)\n" tag (esc (Json.to_string v))
  | exception Failure msg ->
      Printf.printf "%s Failure(%s)\n" tag (esc msg)

let ad12_cases () =
  case_err "T0" "";
  case_err "T1" " ";
  case_err "T2" "\x0a\x0a";
  case_err "T3" "\x09 \x0d\x0a";
  case_err "T4" "\x0c";
  case_err "T5" "\x0b1";
  case_err "T6" "\x00";
  case_err "T7" "\xef\xbb\xbf";
  case_err "T8" "\xef\xbb\xbfx";
  case_err "T9" "\xef\xbb\xbf\xef\xbb\xbf1";
  case_err "T10" " \xef\xbb\xbf1";
  case_err "T11" "\xc2\xa01";
  case_err "T12" "/*";
  case_err "T13" " /* x";
  case_err "T14" "[1, /* x";
  case_err "T15" "1 /* x";
  case_err "T16" "/*\x0a\x0a x";
  case_err "T17" "/**";
  case_err "T18" "/*/";
  case_err "T19" "{/*x*/";
  case_err "T20" "[/*x*/";
  case_err "T21" "//only";
  case_err "T22" "//c\x0a";
  case_err "T23" "/*a*/ /*b";
  case_err "T24" "{\x0a/*x\x0ay*/\x0a\"a\":1";
  case_err "T25" "/x";
  case_err "T26" "/";
  case_err "T27" "[1,/2]";
  case_err "T28" "{\"a\":/*x*/}";
  case_err "T29" "\"unterminated";
  case_err "T30" "\"abc\\";
  case_err "T31" "\"\\x\"";
  case_err "T32" "\"a\\qb\"";
  case_err "T33" "\"\\u00zz\"";
  case_err "T34" "\"\\u041\"";
  case_err "T35" "\"\\u\"";
  case_err "T36" "\"\\u12\x0a34\"";
  case_err "T37" "\"\x01\"";
  case_err "T38" "\"a\x1fb\"";
  case_err "T39" "\"tab\x09here\"";
  case_err "T40" "\"nl\x0ahere\"";
  case_err "T41" "\"\\ud83d\\uzzzz\"";
  case_err "T42" "\"\\ud83d\\u12\"";
  case_err "T43" "{\"bad\\x\":1}";
  case_err "T44" "{\"unterminated:1}";
  case_err "T45" "[\"ok\", \"bad\\y\"]";
  case_err "T46" "\"\\'\"";
  case_err "T47" "\"\\0\"";
  case_err "T48" "{\x0a\"k\": \"v\\x\"\x0a}";
  case_err "T49" "-";
  case_err "T50" "-x";
  case_err "T51" "- 1";
  case_err "T52" "--1";
  case_err "T53" "1.";
  case_err "T54" "1.x";
  case_err "T55" "1.e5";
  case_err "T56" "1e";
  case_err "T57" "1e+";
  case_err "T58" "1e+x";
  case_err "T59" "[1e]";
  case_err "T60" "{\"a\":1.}";
  case_err "T61" "[\x0a1,\x0a2.]\x0a";
  case_err "T62" "-Infinity";
  case_err "T63" "-.5";
  case_err "T64" "1e-";
  case_err "T65" "[0.]";
  case_err "T66" "tru";
  case_err "T67" "nulL";
  case_err "T68" "fals";
  case_err "T69" "t";
  case_err "T70" "n";
  case_err "T71" "[tru]";
  case_err "T72" "{\"a\":nul}";
  case_err "T73" "True";
  case_err "T74" "TRUE";
  case_err "T75" "nan";
  case_err "T76" "nulll";
  case_err "T77" "[falsee]";
  case_err "T78" ".5";
  case_err "T79" "+1";
  case_err "T80" "NaN";
  case_err "T81" "Infinity";
  case_err "T82" "hello";
  case_err "T83" "hello world";
  case_err "T84" "[foo]";
  case_err "T85" "{bar}";
  case_err "T86" "yes";
  case_err "T87" "_x";
  case_err "T88" "$x";
  case_err "T89" "@x";
  case_err "T90" "#";
  case_err "T91" "'single'";
  case_err "T92" "\\";
  case_err "T93" "|";
  case_err "T94" "~1";
  case_err "T95" "(1)";
  case_err "T96" ";";
  case_err "T97" "<tag>";
  case_err "T98" "[\x0a@\x0a]";
  case_err "T99" "\x09\x09@";
  case_err "T100" "\x0a\x0a\x0a x";
  case_err "T101" "[1 2]";
  case_err "T102" "[1;2]";
  case_err "T103" "[1,2";
  case_err "T104" "[1,,2]";
  case_err "T105" "[,]";
  case_err "T106" "[,1]";
  case_err "T107" "[1,}";
  case_err "T108" "[[1,],}";
  case_err "T109" "[1\x0a2]";
  case_err "T110" "[1,\x0a\x0a x]";
  case_err "T111" "[[[[";
  case_err "T112" "[}";
  case_err "T113" "[1]]";
  case_err "T114" "[1,2]]";
  case_err "T115" "[]]";
  case_err "T116" "[1,2] trailing";
  case_err "T117" "[\x0c2]";
  case_err "T118" "[1,\x002]";
  case_err "T119" "{a:1}";
  case_err "T120" "{1:2}";
  case_err "T121" "{,}";
  case_err "T122" "{\"a\" 1}";
  case_err "T123" "{\"a\":}";
  case_err "T124" "{\"a\":1 \"b\":2}";
  case_err "T125" "{\"a\":1,,}";
  case_err "T126" "{\"a\"::1}";
  case_err "T127" "{\"a\":1, \"b\"}";
  case_err "T128" "{\"a\"}";
  case_err "T129" "{\"a\":1,]}";
  case_err "T130" "{\x0a \"a\": 1,\x0a \"b\": tru\x0a}";
  case_err "T131" "{\x0d\x0a\"a\" 1}";
  case_err "T132" "{\"a\";1}";
  case_err "T133" "{]";
  case_err "T134" "{\"a\":1}}";
  case_err "T135" "{{}}";
  case_err "T136" "{\"a\":1,,\"b\":2}";
  case_err "T137" "{:1}";
  case_err "T138" "{\"a\":1,/*x*/}";
  case_err "T139" "{\x0a}";
  case_err "T140" "{\"a\"\x0a:\x0a}";
  case_err "T141" "{\"a\": [1, {\"b\": }]}";
  case_err "T142" "1 2";
  case_err "T143" "true false";
  case_err "T144" "[][]";
  case_err "T145" "{}x";
  case_err "T146" "\"a\"b\"";
  case_err "T147" "01";
  case_err "T148" "0x10";
  case_err "T149" "1a";
  case_err "T150" "nullx";
  case_err "T151" "truex";
  case_err "T152" "1 //c\x0a x";
  case_err "T153" "1 /*c*/ x";
  case_err "T154" "42 43";
  case_err "T155" "[1] [2]";
  case_err "T156" "1\x0b";
  case_err "T157" "1\x0c";
  case_err "T158" "{\"a\":1,}";
  case_err "T159" "[1,2,]";
  case_err "T160" "/*c*/ [true, null]";
  case_err "T161" "\"ok\"";
  case_err "T162" "-0.5e+10";
  case_syn "U0" "" 0;
  case_syn "U1" "   " 0;
  case_syn "U2" "\x0c\x0c" 1;
  case_syn "U3" "\x0b" 0;
  case_syn "U4" "}" 0;
  case_syn "U5" " ]" 1;
  case_syn "U6" ":" 0;
  case_syn "U7" "," 0;
  case_syn "U8" "{,}" 2;
  case_syn "U9" "{\"a\":1,}" 7;
  case_syn "U10" "{\"a\":1 , }" 9;
  case_syn "U11" "{\"a\":1,\x0a}" 8;
  case_syn "U12" "{\"a\":1 x}" 7;
  case_syn "U13" "{abc}" 1;
  case_syn "U14" "{abc:1}" 1;
  case_syn "U15" "[foo bar]" 1;
  case_syn "U16" "hello" 0;
  case_syn "U17" "  hello" 2;
  case_syn "U18" "hi5" 0;
  case_syn "U19" "a_b" 0;
  case_syn "U20" "\"unterminated" 0;
  case_syn "U21" "\"a\" \"b" 4;
  case_syn "U22" "\"a\\\"b" 0;
  case_syn "U23" "\"a\\\\\" x" 6;
  case_syn "U24" "123" 3;
  case_syn "U25" "123" 99;
  case_syn "U26" "@" 0;
  case_syn "U27" "{\"a\":1}" 0;
  case_syn "U28" "[1,2]" 3;
  case_syn "U29" "true" 0;
  case_syn "U30" "{ }" 2;
  case_syn "U31" "[,]" 2;
  case_syn "U32" "x" 5;
  case_syn "U33" "\"\"" 1;
  case_syn "U34" "'a'" 0;
  case_syn "U35" "\\" 0;
  case_syn "U36" "{\"a\"}" 4;
  case_syn "U37" "  {abc}" 3;
  case_syn "U38" "\xef\xbb\xbf{abc}" 3;
  case_syn "U39" "{a:b}" 3;
  case_syn "U40" "[1;2]" 2;
  case_syn "U41" "{\x0c,}" 3;
  case_syn "U42" "{,\x0c}" 2;
  case_syn "U43" "Zebra9" 0;
  case_syn "U44" "[1,}" 3;
  case_ets "V0" "msg" (1) (1);
  case_ets "V1" "" (2) (3);
  case_ets "V2" "multi\x0aline" (10) (200);
  case_ets "V3" "x" (0) (0);
  case_ets "V4" "x" (-1) (-2);
  case_ets "V5" "Expected ',' or ']'" (123) (4567);
  case_exn "V6" "[1,2]";
  case_exn "V7" "{\"a\":true}";
  case_exn "V8" "tru";
  case_exn "V9" "";
  case_exn "V10" "[1 2]";
  case_exn "V11" "{\"a\":1,}";
  ()

let () =
  case_parse "P71" "-0";
  case_parse "P72" "0e999";
  case_parse "P73" "0E-999";
  case_parse "P74" "-0.0e+0";
  case_parse "P75" "1e308";
  case_parse "P76" "1.7976931348623157e308";
  case_parse "P77" "2.2250738585072014e-308";
  case_parse "P78" "5e-324";
  case_parse "P79" "4.9406564584124654e-324";
  case_parse "P80" "1e-323";
  case_parse "P81" "0.30000000000000004";
  case_parse "P82" "123456789012345678901234567890";
  case_parse "P83" "1E+09";
  case_parse "P84" "0.000001";
  case_parse "P85" "9007199254740993";
  case_parse "P86" "1e-999";
  case_parse "P87" "1e999";
  case_parse "P88" "123.456e-7";
  case_parse "P89" "0.5";
  case_parse "P90" "-123456789.987654321e100";
  case_parse "P91" "10";
  case_parse "P92" "100e-2";
  case_parse "P93" "[0,-0,0.0,-0.0,1e0,1E0]";
  case_parse "P94" "00";
  case_parse "P95" "-01";
  case_parse "P96" "01.5";
  case_parse "P97" "1.e5";
  case_parse "P98" "1e+";
  case_parse "P99" "1e+-5";
  case_parse "P100" "1e-+5";
  case_parse "P101" "--1";
  case_parse "P102" "- 1";
  case_parse "P103" "0x10";
  case_parse "P104" "1a";
  case_parse "P105" "NaN";
  case_parse "P106" "Infinity";
  case_parse "P107" "-Infinity";
  case_parse "P108" "1_000";
  case_parse "P109" "1..2";
  case_parse "P110" "1.2.3";
  case_parse "P111" "-e5";
  case_parse "P112" "1ee5";
  case_parse "P113" "1e5e5";
  case_parse "P114" ".5e1";
  case_parse "P115" "+.5";
  case_parse "P116" "0b1";
  case_parse "P117" "\"\\u0000\\u0001\\u001f\"";
  case_parse "P118" "\"\\u007f\\u0080\\u07ff\"";
  case_parse "P119" "\"\\u0800\\uffff\"";
  case_parse "P120" "\"\\ud7ff\\ue000\"";
  case_parse "P121" "\"\\udbff\\udfff\"";
  case_parse "P122" "\"\\ud800\\udc00\"";
  case_parse "P123" "\"\\ud83d\\n\"";
  case_parse "P124" "\"\\ud83d\\ud83d\\ude00\"";
  case_parse "P125" "\"\\ude00\\ud83d\"";
  case_parse "P126" "\"\\ud83d\\\\\"";
  case_parse "P127" "\"\\ud83dA\"";
  case_parse "P128" "\"A\\ud83d\"";
  case_parse "P129" "\"\\u004\"";
  case_parse "P130" "\"\\u12\"";
  case_parse "P131" "\"\\u123g\"";
  case_parse "P132" "\"\\u\"";
  case_parse "P133" "\"\\'\"";
  case_parse "P134" "\"\\0\"";
  case_parse "P135" "\"\\a\"";
  case_parse "P136" "\"a\\";
  case_parse "P137" "\"\\/\"";
  case_parse "P138" "\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"";
  case_parse "P139" "\"\\u0041\\u0042\\u0043\"";
  case_parse "P140" "{\"\\u0061\":1,\"a\":2}";
  case_parse "P141" "{\"a\":1,\"\\u0061\":2}";
  case_parse "P142" "\"tab\\tnewline\\n\"";
  case_parse "P143" "\"\"";
  case_parse "P144" "\" \"";
  case_parse "P145" "\"\\ud83d\\ude00\\ud83d\\ude00\"";
  case_parse "P146" "/**/1";
  case_parse "P147" "/*x*/ /*y*/ /*z*/ 2";
  case_parse "P148" "//only comment";
  case_parse "P149" "//c\x0a";
  case_parse "P150" "1//tail";
  case_parse "P151" "1/*tail*/";
  case_parse "P152" "[1/*x*/,/*y*/2]";
  case_parse "P153" "{\"a\"/*c*/:/*c*/1}";
  case_parse "P154" "/*/";
  case_parse "P155" "/*";
  case_parse "P156" "/* *";
  case_parse "P157" "/* **/";
  case_parse "P158" "/**/";
  case_parse "P159" "/ * */ 1";
  case_parse "P160" "/x";
  case_parse "P161" "/";
  case_parse "P162" "[1,2]//done";
  case_parse "P163" "/* multi\x0aline */ true";
  case_parse "P164" "//\x0d\x0a[3]";
  case_parse "P165" "[/*a*/]";
  case_parse "P166" "{/*a*/}";
  case_parse "P167" "[1,//x\x0a2]";
  case_parse "P168" "{\"a\":1//x\x0a}";
  case_parse "P169" "[1,2,]";
  case_parse "P170" "{\"a\":1,}";
  case_parse "P171" "[[1,],[2,],]";
  case_parse "P172" "{\"a\":{\"b\":2,},}";
  case_parse "P173" "[1,,2]";
  case_parse "P174" "{,\"a\":1}";
  case_parse "P175" "{\"a\":1,,\"b\":2}";
  case_parse "P176" "[,]";
  case_parse "P177" "{,}";
  case_parse "P178" "[1;2]";
  case_parse "P179" "{\"a\";1}";
  case_parse "P180" "{\"a\":1 \"b\":2}";
  case_parse "P181" "[1 2 3]";
  case_parse "P182" "{]";
  case_parse "P183" "[}";
  case_parse "P184" "{\"a\"}";
  case_parse "P185" "{\"a\":}";
  case_parse "P186" "{:1}";
  case_parse "P187" "]";
  case_parse "P188" "}";
  case_parse "P189" ":";
  case_parse "P190" ",";
  case_parse "P191" "[1,2]]";
  case_parse "P192" "{{}}";
  case_parse "P193" "[[]]]";
  case_parse "P194" "{\"a\":1}}";
  case_parse "P195" "true false";
  case_parse "P196" "nullnull";
  case_parse "P197" "truetrue";
  case_parse "P198" "[][]";
  case_parse "P199" "{}{}";
  case_parse "P200" "tru";
  case_parse "P201" "truex";
  case_parse "P202" "nul";
  case_parse "P203" "fals";
  case_parse "P204" "TRUE";
  case_parse "P205" "True";
  case_parse "P206" "nullx";
  case_parse "P207" "falsey";
  case_parse "P208" "n";
  case_parse "P209" "t";
  case_parse "P210" "f";
  case_parse "P211" "true /*c*/";
  case_parse "P212" "null//x";
  case_parse "P213" "\x09\x0d\x0a [ 1 ,\x092 ] \x0d\x0a";
  case_parse "P214" " 1 ";
  case_parse "P215" "{\"b\":1,\"a\":2,\"b\":3,\"c\":4,\"a\":5}";
  case_parse "P216" "{\"a\":{\"x\":1,\"x\":2},\"a\":3}";
  case_parse "P217" "[[[[[[[[[1]]]]]]]]]";
  case_parse "P218" "{\"a\":[{\"b\":[{\"c\":[1,2,{\"d\":null}]}]}]}";
  case_parse "P219" "[true,[false,[null,[\"s\",[1.5,[{},[]]]]]]]";
  case_parse "P220" "{\"\":\"\"}";
  case_parse "P221" "{\" \":{\"  \":1}}";
  case_parse "P222" "[[],{},[[]],{\"a\":[]}]";
  case_parse "P223" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29,\"k30\":30,\"k0\":900}";
  case_parse "P224" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29,\"k30\":30,\"k31\":31,\"k0\":901}";
  case_parse "P225" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29,\"k30\":30,\"k31\":31,\"k32\":32,\"k33\":33,\"k34\":34,\"k35\":35,\"k36\":36,\"k37\":37,\"k38\":38,\"k39\":39,\"k39\":902}";
  case_parse "P226" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29,\"k30\":30,\"k31\":31,\"k32\":32,\"k33\":33,\"k34\":34,\"k35\":35,\"k36\":36,\"k37\":37,\"k38\":38,\"k39\":39,\"k20\":903}";
  case_parse "P227" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29,\"k30\":30,\"k31\":31,\"k32\":32,\"k33\":33,\"k34\":34,\"k35\":35,\"k36\":36,\"k37\":37,\"k38\":38,\"k39\":39,\"k40\":40,\"k41\":41,\"k42\":42,\"k43\":43,\"k44\":44,\"k45\":45,\"k46\":46,\"k47\":47,\"k48\":48,\"k49\":49,\"k50\":50,\"k51\":51,\"k52\":52,\"k53\":53,\"k54\":54,\"k55\":55,\"k56\":56,\"k57\":57,\"k58\":58,\"k59\":59,\"k60\":60,\"k61\":61,\"k62\":62,\"k63\":63,\"k64\":64,\"k65\":65,\"k66\":66,\"k67\":67,\"k68\":68,\"k69\":69,\"k70\":70,\"k71\":71,\"k72\":72,\"k73\":73,\"k74\":74,\"k75\":75,\"k76\":76,\"k77\":77,\"k78\":78,\"k79\":79,\"k80\":80,\"k81\":81,\"k82\":82,\"k83\":83,\"k84\":84,\"k85\":85,\"k86\":86,\"k87\":87,\"k88\":88,\"k89\":89,\"k90\":90,\"k91\":91,\"k92\":92,\"k93\":93,\"k94\":94,\"k95\":95,\"k96\":96,\"k97\":97,\"k98\":98,\"k99\":99}";
  case_parse "P228" "[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77,78,79,80,81,82,83,84,85,86,87,88,89,90,91,92,93,94,95,96,97,98,99]";
  case_parse "P229" "\"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"";
  case_parse "P230" "{\"kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk\":1}";
  case_parse "P231" "\xef\xbb\xbf";
  case_parse "P232" "\xef\xbb\xbf\xef\xbb\xbf1";
  case_parse "P233" " \xef\xbb\xbf1";
  case_parse "P234" "\"\x01\"";
  case_parse "P235" "\"\x1f\"";
  case_parse "P236" "\"\x7f\"";
  case_parse "P237" "\"\xc3\xa9\"";
  case_parse "P238" "\"\xe4\xb8\xad\xe6\x96\x87\"";
  case_parse "P239" "\"\xf0\x9f\x98\x80\"";
  case_parse "P240" "\"\xff\"";
  case_parse "P241" "\"\xc3\"";
  case_parse "P242" "\xc2\xa01";
  case_parse "P243" "[1,\x002]";
  case_parse "P244" "\"a\x00b\"";
  case_parse "P245" "\x0b1";
  case_parse "P246" "\x0c1";
  case_parse "P247" "1\x0b";
  case_parse "P248" "[1,\x0c2]";
  case_pretty "Q0" "null";
  case_pretty "Q1" "true";
  case_pretty "Q2" "42";
  case_pretty "Q3" "\"s\"";
  case_pretty "Q4" "[]";
  case_pretty "Q5" "{}";
  case_pretty "Q6" "[1]";
  case_pretty "Q7" "{\"a\":1}";
  case_pretty "Q8" "[1,2,3]";
  case_pretty "Q9" "{\"a\":1,\"b\":[true,null]}";
  case_pretty "Q10" "[[[]]]";
  case_pretty "Q11" "{\"a\":{}}";
  case_pretty "Q12" "[{},[]]";
  case_pretty "Q13" "{\"x\":[{\"y\":[1,{\"z\":null}]}]}";
  case_pretty "Q14" "{\"a\\nb\":\"c\\td\",\"e\":[1.50,-0]}";
  case_pretty "Q15" "{\"a\":1,\"a\":2}";
  case_pretty "Q16" "[[1,2],[3,[4,5]],6]";
  case_pretty "Q17" "{\"deep\":{\"deep\":{\"deep\":{\"deep\":[1]}}}}";
  case_pretty "Q18" "[0.1,1e100,-123.456E-7]";
  case_pretty "Q19" "[\"\\u0001\",\"\\ud83d\\ude00\"]";
  case_find "R0" "{\"a\":1,\"b\":2,\"a\":3}" "a";
  case_find "R1" "{\"a\":1}" "b";
  case_find "R2" "{\"\":7}" "";
  case_find "R3" "[1,2]" "a";
  case_find "R4" "\"str\"" "a";
  case_find "R5" "{\"a\":{\"b\":2}}" "a";
  case_find "R6" "{\"A\":1}" "a";
  case_find "R7" "{\"\\u0061\":9}" "a";
  case_equal "S0" "1" "1.0";
  case_equal "S1" "1" "1e0";
  case_equal "S2" "-0" "0";
  case_equal "S3" "0.1" "0.100";
  case_equal "S4" "9007199254740993" "9007199254740992";
  case_equal "S5" "1e999" "2e999";
  case_equal "S6" "-1e999" "1e999";
  case_equal "S7" "\"a\"" "\"\\u0061\"";
  case_equal "S8" "[1,2]" "[1.0,2.00]";
  case_equal "S9" "{\"a\":1,\"b\":2}" "{\"b\":2,\"a\":1}";
  case_equal "S10" "{\"a\":1,\"a\":2}" "{\"a\":2}";
  case_equal "S11" "{\"a\":1}" "{\"a\":1,\"b\":2}";
  case_equal "S12" "null" "false";
  case_equal "S13" "true" "1";
  case_equal "S14" "[]" "{}";
  case_equal "S15" "[[1],[2]]" "[[1],[2.0]]";
  case_equal "S16" "5e-324" "0";
  case_equal "S17" "5e-324" "4.9406564584124654e-324";
  case_equal "S18" "{\"x\":[1,{\"y\":\"z\"}]}" "{\"x\":[1.0,{\"y\":\"z\"}]}";
  case_equal "S19" "12345678901234567890" "12345678901234567891";
  ad12_cases ();
  case_parse "P249" (nest_obj 100);
  case_parse "P254" (nest_mixed 256);
  case_parse "P250" (nest_obj 510);
  case_parse "P251" (nest_obj 511);
  case_parse "P252" (nest_obj 512);
  case_parse "P253" (nest 511);
  case_parse "P64" (nest 512);
  case_parse "P65" (nest 513);
  case_parse "P255" (nest_mixed 257);
  case_err "TD0" (nest 514);
  case_err "TD1" (nest_obj 513);
  case_err "TD2" (nest_mixed 300)
