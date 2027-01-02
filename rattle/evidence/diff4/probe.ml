let hex s =
  let b = Buffer.create 64 in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b

let show label input =
  match Json.parse input with
  | Ok v -> Printf.printf "%s ok %s pretty=%s\n" label (hex (Json.to_string v)) (hex (Json.to_string_pretty v))
  | Error e ->
      Printf.printf "%s err msg=%s off=%d line=%d col=%d ets=%s syn=%s\n" label
        (hex e.message) e.offset e.line e.column (hex (Json.error_to_string e))
        (hex (Json.syntax_error_string input e))

let () =
  let cases =
    [
      ("empty", ""); ("space", "  \t\r\n "); ("bom", "\xef\xbb\xbf{}");
      ("bom2", " \xef\xbb\xbf{}"); ("bom-mid", "[\xef\xbb\xbf1]");
      ("comment-line", "// hi\n42"); ("comment-line-eof", "42 // hi");
      ("comment-block", "/*x*/[1,/*y*/2]"); ("comment-unterm", "/*x");
      ("comment-unterm2", "/*"); ("comment-slash", "/*/"); ("comment-nested", "/* /* */ 1");
      ("slash", "/"); ("slash-x", "/x");
      ("trail-arr", "[1,2,]"); ("trail-obj", "{\"a\":1,}");
      ("comma-only-arr", "[,]"); ("comma-only-obj", "{,}");
      ("double-comma", "[1,,2]"); ("obj-double-comma", "{\"a\":1,,}");
      ("num-01", "01"); ("num-neg", "-"); ("num-negdot", "-.5");
      ("num-dot", "1."); ("num-exp", "1e"); ("num-exp-sign", "1e+");
      ("num-plus", "+1"); ("num-leading-dot", ".5"); ("num-hex", "0x10");
      ("num-keep", "-0.50E+007"); ("num-big", "123456789012345678901234567890.5e999");
      ("lit-tru", "tru"); ("lit-truex", "truex"); ("lit-nulll", "nulll");
      ("lit-True", "True"); ("lit-fals", "fals");
      ("str-esc", "\"a\\\"b\\\\c\\/d\\be\\ff\\ng\\rh\\ti\"");
      ("str-uni", "\"\\u0041\\u00e9\\u20ac\\u0000\\u001f\"");
      ("str-pair", "\"\\ud83d\\ude00\""); ("str-lone-high", "\"\\ud800x\"");
      ("str-high-nonlow", "\"\\ud800\\u0041\""); ("str-high-escn", "\"\\ud800\\n\"");
      ("str-lone-low", "\"\\udc00\""); ("str-badhex", "\"\\u00g1\"");
      ("str-shorthex", "\"\\u041\""); ("str-shorthex-eof", "\"\\u04");
      ("str-badesc", "\"\\x\""); ("str-ctrl", "\"a\x01b\"");
      ("str-tab-raw", "\"a\tb\""); ("str-unterm", "\"abc");
      ("str-backslash-eof", "\"abc\\"); ("str-del-raw", "\"\x7f\x80\xff\"");
      ("obj-unquoted", "{a:1}"); ("obj-no-colon", "{\"a\" 1}");
      ("obj-no-value", "{\"a\":}"); ("obj-no-close", "{\"a\":1");
      ("arr-no-close", "[1,2"); ("arr-no-sep", "[1 2]");
      ("trailing", "1 2"); ("trailing-comment", "1 /*x*/ 2");
      ("dup", "{\"a\":1,\"b\":2,\"a\":3}");
      ("dup-many", "{" ^ String.concat "," (List.init 40 (fun i -> Printf.sprintf "\"k%d\":%d" (i mod 7) i)) ^ "}");
      ("lines", "{\n  \"a\": [\n1,\ntru\n]\n}");
      ("crlf-err", "[\r\n x]");
      ("syn-empty-obj-comma", "{,}"); ("syn-ident", "hello");
      ("syn-obj-nocolon", "{abc}"); ("syn-obj-colon-ident", "{\"a\": hello}");
      ("syn-close", "}"); ("syn-colon", ":"); ("syn-comma", ",");
      ("syn-bracket", "]"); ("syn-unterminated", "\"abc");
      ("syn-escaped-quote-odd", "\"a\\\"");
      ("syn-formfeed", "\x0c");
      ("pretty-nested", "{\"a\":[1,{\"b\":[]},{}],\"c\":{}}");
      ("deep-3", "[[[1]]]");
    ]
  in
  List.iter (fun (l, s) -> show l s) cases;
  List.iter
    (fun n ->
      let s = String.make n '[' ^ "1" ^ String.make n ']' in
      match Json.parse s with
      | Ok v -> Printf.printf "deep-%d ok len=%d\n" n (String.length (Json.to_string v))
      | Error e -> Printf.printf "deep-%d err msg=%s off=%d line=%d col=%d\n" n (hex e.message) e.offset e.line e.column)
    [ 511; 512; 513; 514; 600 ];
  (* depth fail offset with whitespace before the too-deep bracket *)
  let s = String.make 513 '[' ^ " [1]" ^ String.make 513 ']' in
  show "deep-ws" s
