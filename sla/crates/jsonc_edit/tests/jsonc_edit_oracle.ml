(* Differential oracle for the jsonc_edit crate. The runner
   compiles the verbatim lib/json.ml and lib/jsonc_edit.ml
   with this file; prints canonical lines identical in format
   to jsonc_edit_harness.sla. *)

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

let value_of_idx = function
  | 0 -> Json.String "v"
  | 1 -> Json.Array [ Json.String "p1"; Json.String "p2" ]
  | 2 -> Json.Array []
  | 3 -> Json.Object [ ("k", Json.Number "1.50") ]
  | 4 -> Json.Object []
  | 5 -> Json.Number "-0.5e2"
  | 6 -> Json.Bool true
  | 7 -> Json.Null
  | 8 -> Json.String "a\"b\\c\nd\te\001f"
  | 9 -> Json.Object [ ("x", Json.Array [ Json.Object [ ("y", Json.Bool false) ] ]) ]
  | 10 -> Json.Object [ ("a\"b", Json.Number "1") ]
  | 11 -> Json.String "\xc3\xa9"
  | 12 -> Json.Array [ Json.Number "1"; Json.Number "2" ]
  | _ -> Json.Object [ ("a", Json.Number "1"); ("b", Json.Array [ Json.String "s" ]) ]

let docs =
  [
    "{}";
    "{ }";
    "{ /* c */ }";
    "{\"a\": 1}";
    "{\n  \"a\": 1\n}";
    "{\n  \"a\": 1,\n}";
    "{\n  \"a\": 1, \"b\": 2\n}";
    "{\"plugins\": [\"x\"]}";
    "{\n  // comment\n  \"plugins\": [\n    \"a\",\n    \"b\"\n  ]\n}";
    "{\"a\": {\"b\": 1}}";
    "{\"a\": 5}";
    "{\"a\": [1,2]}";
    "[]";
    "not json";
    "";
    "{\"a\":1,\"a\":2}";
    "{\"a\" : \"x,y\"}";
    "{\"a\": \"{not}\"}";
    "{'a': 1}";
    "{\"a\": 1 /* tail */}";
    "{\"a\": [{\"b\": [1, {\"c\": 2}]}]}";
    "{\"a\":1} trailing";
    "  {\"a\":1}  ";
    "{\"a\": true, \"b\": null}";
    "{\"a\": 1,}";
    "{\n\"a\": 1,\n\"b\": 2,\n}";
    "{\"a\": \"unterminated}";
    "{\"a\": }";
    "{\"a\" 1}";
    "{a: 1}";
    "{\n  \"a\": {\n    \"b\": 1\n  }\n}";
    "{\"a\":/*x*/1}";
    "{\"a\": \"x\" /* mid */, \"b\": 2}";
  ]

let modify_cases =
  [
    (0, [ "a" ], 0); (1, [ "a" ], 1); (2, [ "a" ], 3); (3, [ "a" ], 0);
    (3, [ "b" ], 5); (4, [ "b" ], 1); (5, [ "b" ], 0); (6, [ "c" ], 6);
    (6, [ "a" ], 7); (7, [ "plugins" ], 1); (8, [ "plugins" ], 1);
    (8, [ "other" ], 2); (9, [ "a"; "b" ], 5); (9, [ "a"; "c" ], 0);
    (9, [ "a" ], 3); (10, [ "a"; "b" ], 0); (11, [ "a"; "b" ], 0);
    (12, [ "a" ], 0); (13, [ "a" ], 0); (14, [ "a" ], 0); (15, [ "a" ], 5);
    (16, [ "a" ], 0); (17, [ "b" ], 0); (18, [ "a" ], 0); (19, [ "b" ], 0);
    (20, [ "a" ], 2); (21, [ "a" ], 0); (22, [ "b" ], 0); (23, [ "b" ], 9);
    (24, [ "b" ], 0); (25, [ "c" ], 0); (26, [ "a" ], 0); (27, [ "a" ], 0);
    (28, [ "a" ], 0); (29, [ "a" ], 0); (30, [ "a"; "b" ], 12);
    (30, [ "a"; "c"; "d" ], 0); (31, [ "a" ], 5); (32, [ "b" ], 0);
    (3, [ "x"; "y"; "z" ], 10); (0, [ "x"; "y" ], 8); (4, [ "a" ], 11);
    (0, [], 0); (9, [ "a"; "b"; "c" ], 0); (7, [ "plugins" ], 13);
  ]

let remove_cases =
  [
    (3, [ "a" ]); (3, [ "b" ]); (4, [ "a" ]); (6, [ "a" ]); (6, [ "b" ]);
    (23, [ "a" ]); (23, [ "b" ]); (25, [ "a" ]); (25, [ "b" ]); (5, [ "a" ]);
    (24, [ "a" ]); (8, [ "plugins" ]); (9, [ "a"; "b" ]); (9, [ "a"; "c" ]);
    (10, [ "a"; "b" ]); (15, [ "a" ]); (19, [ "a" ]); (32, [ "a" ]);
    (32, [ "b" ]); (0, [ "a" ]); (12, [ "a" ]); (13, [ "a" ]);
    (30, [ "a"; "b" ]); (20, [ "a" ]); (3, []); (16, [ "a" ]); (21, [ "a" ]);
  ]

let path_str path = String.concat "/" path

(* --- AD7 expanded coverage (ad7_ cases) --- *)
let ad7_m label doc path value =
  match Jsonc_edit.modify doc path value with
  | None -> Printf.printf "ad7 M %s -> none\n" label
  | Some r -> Printf.printf "ad7 M %s -> %s\n" label (esc r)

let ad7_r label doc path =
  match Jsonc_edit.remove doc path with
  | None -> Printf.printf "ad7 R %s -> none\n" label
  | Some r -> Printf.printf "ad7 R %s -> %s\n" label (esc r)

let ad7_fmt label depth value =
  Printf.printf "ad7 FMT %s -> %s\n" label
    (esc (Jsonc_edit.format_value depth value))

let ad7_ss label text at =
  match Jsonc_edit.scan_string text at with
  | None -> Printf.printf "ad7 SS %s -> none\n" label
  | Some (v, next) -> Printf.printf "ad7 SS %s -> %s@%d\n" label (esc v) next

let ad7_sk label text at =
  Printf.printf "ad7 SK %s -> %d\n" label
    (Jsonc_edit.skip_ws_comments text at)

let ad7_sv label text at =
  Printf.printf "ad7 SV %s -> %d\n" label (Jsonc_edit.scan_value text at)

let ad7_sp label doc start key =
  match Jsonc_edit.find_property_span doc start key with
  | None -> Printf.printf "ad7 SP %s -> none\n" label
  | Some None -> Printf.printf "ad7 SP %s -> absent\n" label
  | Some (Some (ks, vs, ve)) ->
      Printf.printf "ad7 SP %s -> %d,%d,%d\n" label ks vs ve

let ad7_run () =
  ad7_m "c_line_eof" "{\n  \"a\": 1\n} // tail" ["b"] (Json.Number "2");
  ad7_m "c_line_before_close" "{\n  \"a\": 1\n  // last\n}" ["b"] (Json.Number "2");
  ad7_m "c_line_before_close_tc" "{\n  \"a\": 1,\n  // last\n}" ["b"] (Json.Number "2");
  ad7_m "c_block_key_colon" "{\"a\" /*k*/ : 1}" ["a"] (Json.Number "9");
  ad7_m "c_block_colon_val" "{\"a\": /*v*/ 1}" ["a"] (Json.Number "9");
  ad7_m "c_block_val_comma" "{\"a\": 1 /*v*/, \"b\": 2}" ["a"] (Json.Number "9");
  ad7_m "c_block_after_comma" "{\"a\": 1, /*v*/ \"b\": 2}" ["c"] (Json.Number "9");
  ad7_m "c_nested_block" "{\"a\": /* /* */ 1}" ["a"] (Json.Number "9");
  ad7_m "c_block_quotes_braces" "{\"a\": /* \" } ] , */ 1, \"b\": 2}" ["b"] (Json.Number "9");
  ad7_m "c_line_braces" "{\n  // } ] \" ,\n  \"a\": 1\n}" ["a"] (Json.Number "9");
  ad7_m "c_only_multiline" "{\n  /* one */\n  // two\n}" ["a"] (Json.Array [Json.Number "1"]);
  ad7_m "c_between_props_insert" "{\n  \"a\": 1,\n  /* mid */\n  \"b\": 2\n}" ["c"] (Json.Number "3");
  ad7_m "c_tc_comment_close" "{\n  \"a\": 1, /* tc */\n}" ["b"] (Json.Number "2");
  ad7_m "c_before_doc_block" "/* head */ {\"a\": 1}" ["b"] (Json.Number "2");
  ad7_m "c_before_doc_line" "// head\n{\"a\": 1}" ["b"] (Json.Number "2");
  ad7_m "c_star_slash_in_line" "{\n  // */ still comment\n  \"a\": 1\n}" ["b"] (Json.Number "2");
  ad7_m "c_block_stars" "{\"a\": /*** x ***/ 1}" ["a"] (Json.Number "9");
  ad7_m "ws_tabs" "{\n\t\"a\":\t1,\n\t\"b\": 2\n}" ["c"] (Json.Number "3");
  ad7_m "ws_crlf" "{\r\n  \"a\": 1\r\n}" ["b"] (Json.Number "2");
  ad7_m "ws_crlf_replace" "{\r\n  \"a\": 1,\r\n  \"b\": 2\r\n}" ["a"] (Json.Array [Json.String "x"]);
  ad7_m "ws_cr_only" "{\r\"a\": 1\r}" ["b"] (Json.Number "2");
  ad7_m "ws_formfeed" "{\x0c\"a\": 1}" ["a"] (Json.Number "9");
  ad7_m "ws_vtab" "{\x0b\"a\": 1}" ["a"] (Json.Number "9");
  ad7_m "ws_nbsp_before" "\xc2\xa0{\"a\": 1}" ["a"] (Json.Number "9");
  ad7_m "ws_bom_before" "\xef\xbb\xbf{\"a\": 1}" ["a"] (Json.Number "9");
  ad7_m "ws_many_blank_lines" "{\n\n\n  \"a\": 1\n\n\n}" ["b"] (Json.Number "2");
  ad7_m "ws_no_newline_insert" "{\"a\":1,\"b\":2}" ["c"] (Json.Object [("x", Json.Number "1")]);
  ad7_m "ws_space_before_close" "{\"a\": 1   }" ["b"] (Json.Number "2");
  ad7_m "ws_tab_before_close_tc" "{\"a\": 1,\t}" ["b"] (Json.Number "2");
  ad7_m "k_esc_quote" "{\"a\\\"b\": 1}" ["a\"b"] (Json.Number "9");
  ad7_m "k_esc_quote_insert" "{\"a\": 1}" ["x\"y"] (Json.Number "9");
  ad7_m "k_esc_backslash" "{\"a\\\\b\": 1}" ["a\\b"] (Json.Number "9");
  ad7_m "k_esc_backslash_insert" "{}" ["x\\y"] (Json.Number "9");
  ad7_m "k_esc_n_decodes_n" "{\"a\\nb\": 1}" ["anb"] (Json.Number "9");
  ad7_m "k_esc_n_not_newline" "{\"a\\nb\": 1}" ["a\nb"] (Json.Number "9");
  ad7_m "k_esc_u_decodes_u" "{\"\\u0061\": 1}" ["u0061"] (Json.Number "9");
  ad7_m "k_esc_u_not_a" "{\"\\u0061\": 1}" ["a"] (Json.Number "9");
  ad7_m "k_esc_slash" "{\"a\\/b\": 1}" ["a/b"] (Json.Number "9");
  ad7_m "k_esc_tab_decodes_t" "{\"a\\tb\": 1}" ["atb"] (Json.Number "9");
  ad7_m "k_empty" "{\"\": 1}" [""] (Json.Number "9");
  ad7_m "k_empty_insert" "{\"a\": 1}" [""] (Json.Number "9");
  ad7_m "k_space_dot" "{\"a b.c\": 1}" ["a b.c"] (Json.Number "9");
  ad7_m "k_unicode" "{\"caf\xc3\x83\xc2\xa9\": 1}" ["caf\xc3\xa9"] (Json.Number "9");
  ad7_m "k_unicode_insert" "{}" ["\xe2\x82\xac"] (Json.Number "9");
  ad7_m "k_newline_insert" "{}" ["a\nb"] (Json.Number "9");
  ad7_m "k_tab_insert" "{}" ["a\tb"] (Json.Number "9");
  ad7_m "k_ctrl_insert" "{}" ["a\x01\x1fb"] (Json.Number "9");
  ad7_m "k_nul_insert" "{}" ["a\x00b"] (Json.Number "9");
  ad7_m "k_nul_in_doc" "{\"a\x00b\": 1}" ["a\x00b"] (Json.Number "9");
  ad7_m "k_dup_esc_plain" "{\"a\": 1, \"\\u0061\": 2}" ["a"] (Json.Number "9");
  ad7_m "k_dup_plain_esc_u" "{\"\\u0061\": 1, \"a\": 2}" ["u0061"] (Json.Number "9");
  ad7_m "dup_modify_last" "{\"a\": 1, \"a\": 2, \"b\": 3}" ["a"] (Json.Number "9");
  ad7_m "dup_modify_triple" "{\"a\":1,\"a\":2,\"a\":3}" ["a"] (Json.String "z");
  ad7_m "dup_nested_obj_last" "{\"a\": 1, \"a\": {\"b\": 2}}" ["a"; "b"] (Json.Number "9");
  ad7_m "dup_nested_scalar_last" "{\"a\": {\"b\": 1}, \"a\": 5}" ["a"; "b"] (Json.Number "9");
  ad7_m "dup_insert_after" "{\"a\": 1, \"a\": 2}" ["b"] (Json.Number "9");
  ad7_m "num_raw_0" "{\"a\": 1}" ["a"] (Json.Number "0");
  ad7_m "num_raw_1" "{\"a\": 1}" ["a"] (Json.Number "-0");
  ad7_m "num_raw_2" "{\"a\": 1}" ["a"] (Json.Number "1.0");
  ad7_m "num_raw_3" "{\"a\": 1}" ["a"] (Json.Number "0.1");
  ad7_m "num_raw_4" "{\"a\": 1}" ["a"] (Json.Number "0.30000000000000004");
  ad7_m "num_raw_5" "{\"a\": 1}" ["a"] (Json.Number "1e100");
  ad7_m "num_raw_6" "{\"a\": 1}" ["a"] (Json.Number "1E+9");
  ad7_m "num_raw_7" "{\"a\": 1}" ["a"] (Json.Number "1e-9");
  ad7_m "num_raw_8" "{\"a\": 1}" ["a"] (Json.Number "5e-324");
  ad7_m "num_raw_9" "{\"a\": 1}" ["a"] (Json.Number "1.7976931348623157e308");
  ad7_m "num_raw_10" "{\"a\": 1}" ["a"] (Json.Number "123456789012345678901234567890");
  ad7_m "num_raw_11" "{\"a\": 1}" ["a"] (Json.Number "3.141592653589793238462643383279");
  ad7_m "num_raw_12" "{\"a\": 1}" ["a"] (Json.Number "-1.5E-10");
  ad7_m "num_raw_13" "{\"a\": 1}" ["a"] (Json.Number "100.00");
  ad7_m "num_raw_14" "{\"a\": 1}" ["a"] (Json.Number "0.000001");
  ad7_m "num_raw_15" "{\"a\": 1}" ["a"] (Json.Number "9007199254740993");
  ad7_m "num_insert_obj" "{}" ["pi"] (Json.Object [("v", Json.Number "3.141592653589793")]);
  ad7_m "num_insert_arr" "{}" ["xs"] (Json.Array [Json.Number "0.1"; Json.Number "0.2"; Json.Number "0.30000000000000004"]);
  ad7_m "num_replace_float_doc" "{\"a\": 1.50e+03, \"b\": 2}" ["a"] (Json.Number "2.5");
  ad7_m "num_doc_scalar_e" "{\"a\": 1e5}" ["a"] (Json.String "v");
  ad7_m "num_doc_scalar_negzero" "{\"a\": -0}" ["a"] (Json.String "v");
  ad7_m "num_doc_scalar_dot" "{\"a\": 1.}" ["a"] (Json.String "v");
  ad7_m "num_doc_scalar_plus" "{\"a\": +1}" ["a"] (Json.String "v");
  ad7_m "num_doc_scalar_hex" "{\"a\": 0x10}" ["a"] (Json.String "v");
  ad7_m "num_raw_invalid_kept" "{\"a\": 1}" ["a"] (Json.Number "1..2");
  ad7_m "num_raw_empty_kept" "{\"a\": 1}" ["a"] (Json.Number "");
  ad7_m "s_empty" "{\"a\": 1}" ["a"] (Json.String "");
  ad7_m "s_braces" "{\"a\": 1}" ["a"] (Json.String "}]\",:,[{");
  ad7_m "s_slash" "{\"a\": 1}" ["a"] (Json.String "a/b");
  ad7_m "s_del" "{\"a\": 1}" ["a"] (Json.String "a\x7fb");
  ad7_m "s_all_bytes" "{\"a\": 1}" ["a"] (Json.String "\x00\x01\x02\x03\x04\x05\x06\x07\x08\t\n\x0b\x0c\r\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\x1b\x1c\x1d\x1e\x1f !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~\x7f\x80\x81\x82\x83\x84\x85\x86\x87\x88\x89\x8a\x8b\x8c\x8d\x8e\x8f\x90\x91\x92\x93\x94\x95\x96\x97\x98\x99\x9a\x9b\x9c\x9d\x9e\x9f\xa0\xa1\xa2\xa3\xa4\xa5\xa6\xa7\xa8\xa9\xaa\xab\xac\xad\xae\xaf\xb0\xb1\xb2\xb3\xb4\xb5\xb6\xb7\xb8\xb9\xba\xbb\xbc\xbd\xbe\xbf\xc0\xc1\xc2\xc3\xc4\xc5\xc6\xc7\xc8\xc9\xca\xcb\xcc\xcd\xce\xcf\xd0\xd1\xd2\xd3\xd4\xd5\xd6\xd7\xd8\xd9\xda\xdb\xdc\xdd\xde\xdf\xe0\xe1\xe2\xe3\xe4\xe5\xe6\xe7\xe8\xe9\xea\xeb\xec\xed\xee\xef\xf0\xf1\xf2\xf3\xf4\xf5\xf6\xf7\xf8\xf9\xfa\xfb\xfc\xfd\xfe\xff");
  ad7_m "s_ctrl_range" "{\"a\": 1}" ["a"] (Json.String "\x00\x01\x02\x03\x04\x05\x06\x07\x08\t\n\x0b\x0c\r\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\x1b\x1c\x1d\x1e\x1f");
  ad7_m "s_emoji" "{\"a\": 1}" ["a"] (Json.String "\xf0\x9f\x98\x80");
  ad7_m "s_long" "{}" ["a"] (Json.String "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");
  ad7_m "s_doc_escapes_replace" "{\"a\": \"\\u00e9\\n\\t\\\\\\\"\"}" ["a"] (Json.String "v");
  ad7_m "s_doc_raw_ctrl" "{\"a\": \"x\x01y\", \"b\": 2}" ["b"] (Json.Number "9");
  ad7_m "n_create_depth5" "{}" ["a"; "b"; "c"; "d"; "e"] (Json.Number "1");
  ad7_m "n_existing_depth5" "{\"a\":{\"b\":{\"c\":{\"d\":{\"e\":1}}}}}" ["a"; "b"; "c"; "d"; "e"] (Json.Number "9");
  ad7_m "n_create_at_depth3" "{\"a\":{\"b\":{}}}" ["a"; "b"; "c"; "d"] (Json.Array [Json.Number "1"]);
  ad7_m "n_inter_array" "{\"a\": [1, 2]}" ["a"; "b"] (Json.Number "9");
  ad7_m "n_inter_string" "{\"a\": \"s\"}" ["a"; "b"; "c"] (Json.Number "9");
  ad7_m "n_inter_bool" "{\"a\": true}" ["a"; "b"] (Json.Number "9");
  ad7_m "n_inter_null" "{\"a\": null}" ["a"; "b"] (Json.Number "9");
  ad7_m "n_inter_number_tc" "{\"a\": 5,}" ["a"; "b"] (Json.Number "9");
  ad7_m "n_insert_nested_empty" "{\"a\": {}}" ["a"; "b"] (Json.Object [("x", Json.Number "1")]);
  ad7_m "n_insert_nested_comment_empty" "{\"a\": { /* c */ }}" ["a"; "b"] (Json.Number "9");
  ad7_m "n_insert_nested_tc" "{\n  \"a\": {\n    \"b\": 1,\n  }\n}" ["a"; "c"] (Json.Number "9");
  ad7_m "n_create_inter_tc_parent" "{\n  \"a\": 1,\n}" ["x"; "y"] (Json.Number "9");
  ad7_m "n_create_inter_empty_parent" "{}" ["x"; "y"; "z"] (Json.Array [Json.String "s"]);
  ad7_m "n_same_segment_repeat" "{\"a\": {\"a\": {\"a\": 1}}}" ["a"; "a"; "a"] (Json.Number "9");
  ad7_m "n_deep_doc_replace_top" "{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":1}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}" ["a"] (Json.Number "9");
  ad7_m "n_array_of_objects_value" "{}" ["a"] (Json.Array [Json.Object [("x", Json.Number "1")]; Json.Object []; Json.Array []; Json.Array [Json.Array [Json.Number "2"]]]);
  ad7_m "n_obj_dup_keys_value" "{}" ["a"] (Json.Object [("k", Json.Number "1"); ("k", Json.Number "2")]);
  ad7_m "n_obj_empty_key_value" "{}" ["a"] (Json.Object [("", Json.Number "1"); ("b", Json.Null)]);
  ad7_m "n_obj_esc_keys_value" "{}" ["a"] (Json.Object [("a\"b", Json.Number "1"); ("c\\d", Json.Number "2"); ("e\nf", Json.Number "3")]);
  ad7_m "n_many_props_insert" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29}" ["zz"] (Json.Number "9");
  ad7_m "n_many_props_replace_mid" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29}" ["k15"] (Json.String "mid");
  ad7_m "err_m_0" "{" ["a"] (Json.Number "9");
  ad7_m "err_m_1" "{\"a\"" ["a"] (Json.Number "9");
  ad7_m "err_m_2" "{\"a\":" ["a"] (Json.Number "9");
  ad7_m "err_m_3" "{\"a\":1" ["a"] (Json.Number "9");
  ad7_m "err_m_4" "{\"a\":1," ["a"] (Json.Number "9");
  ad7_m "err_m_5" "{," ["a"] (Json.Number "9");
  ad7_m "err_m_6" "{\"a\":1,,\"b\":2}" ["a"] (Json.Number "9");
  ad7_m "err_m_7" "{\"a\"::1}" ["a"] (Json.Number "9");
  ad7_m "err_m_8" "{\"a\":1 \"b\":2}" ["a"] (Json.Number "9");
  ad7_m "err_m_9" "{\"a\":1;\"b\":2}" ["a"] (Json.Number "9");
  ad7_m "err_m_10" "[{\"a\":1}]" ["a"] (Json.Number "9");
  ad7_m "err_m_11" "\"str\"" ["a"] (Json.Number "9");
  ad7_m "err_m_12" "123" ["a"] (Json.Number "9");
  ad7_m "err_m_13" "true" ["a"] (Json.Number "9");
  ad7_m "err_m_14" "null" ["a"] (Json.Number "9");
  ad7_m "err_m_15" "{\"a\":[1,2}" ["a"] (Json.Number "9");
  ad7_m "err_m_16" "{\"a\":{]}" ["a"] (Json.Number "9");
  ad7_m "err_m_17" "{\"a\":]}" ["a"] (Json.Number "9");
  ad7_m "err_m_18" "{\"a\":}" ["a"] (Json.Number "9");
  ad7_m "err_m_19" "{\"a\": ,}" ["a"] (Json.Number "9");
  ad7_m "err_m_20" "{\"a\"  :  }" ["a"] (Json.Number "9");
  ad7_m "err_m_21" "{\"a\": /*x*/}" ["a"] (Json.Number "9");
  ad7_m "err_m_22" "{\"a\": //x\n}" ["a"] (Json.Number "9");
  ad7_m "err_m_23" "}" ["a"] (Json.Number "9");
  ad7_m "err_m_24" "{]" ["a"] (Json.Number "9");
  ad7_m "err_m_25" "{\"a\":1}}" ["a"] (Json.Number "9");
  ad7_m "err_m_26" "{\"a\":1} {\"b\":2}" ["a"] (Json.Number "9");
  ad7_m "err_m_27" "/* unclosed {\"a\":1}" ["a"] (Json.Number "9");
  ad7_m "err_m_28" "// only comment" ["a"] (Json.Number "9");
  ad7_m "err_m_29" "{\"a\": \"unterminated}" ["a"] (Json.Number "9");
  ad7_m "err_m_30" "{\"a\\\": 1}" ["a"] (Json.Number "9");
  ad7_m "err_m_31" "{123: 1}" ["a"] (Json.Number "9");
  ad7_m "err_m_32" "{\"a\":1, \"b\"}" ["a"] (Json.Number "9");
  ad7_m "err_m_33" "{\"a\":1, \"b\":}" ["a"] (Json.Number "9");
  ad7_m "err_m_34" "{\"a\":1, 2}" ["a"] (Json.Number "9");
  ad7_m "err_m_35" "" ["a"] (Json.Number "9");
  ad7_m "err_m_insert_malformed" "{\"a\":1 \"b\":2}" ["c"] (Json.Number "9");
  ad7_m "err_m_nested_malformed" "{\"a\": {\"b\" 1}}" ["a"; "c"] (Json.Number "9");
  ad7_m "err_m_empty_path_obj" "{\"a\":1}" [] (Json.Number "9");
  ad7_m "x_insert_line_comment_close" "{\n  \"a\": 1\n  //x}" ["b"] (Json.Number "2");
  ad7_m "x_insert_line_comment_tc_close" "{\n  \"a\": 1,\n  //x}" ["b"] (Json.Number "2");
  ad7_m "x_insert_comment_no_newline" "{\"a\": 1 /*x*/}" ["b"] (Json.Number "2");
  ad7_m "x_modify_dup_comment" "{\"a\": /*1*/ 1, \"a\": /*2*/ 2}" ["a"] (Json.Number "9");
  ad7_m "x_num_raw_007" "{\"a\": 1}" ["a"] (Json.Number "007");
  ad7_m "x_num_raw_plus_dot" "{\"a\": 1}" ["a"] (Json.Number "+.5");
  ad7_m "x_num_raw_1e" "{\"a\": 1}" ["a"] (Json.Number "1e");
  ad7_m "x_num_raw_nan" "{\"a\": 1}" ["a"] (Json.Number "NaN");
  ad7_m "x_num_raw_infinity" "{\"a\": 1}" ["a"] (Json.Number "Infinity");
  ad7_m "x_deep_value_obj" "{}" ["a"] (Json.Object [("a", Json.Object [("a", Json.Object [("a", Json.Object [("a", Json.Number "1")])])])]);
  ad7_m "x_long_key_insert" "{}" ["kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk"] (Json.Number "1");
  ad7_m "x_long_key_doc" "{\"kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk\": 1}" ["kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk"] (Json.Number "9");
  ad7_m "x_replace_bool_null" "{\"a\": false, \"b\": null}" ["b"] (Json.Bool true);
  ad7_m "x_insert_after_array_value_tc" "{\"a\": [1, 2,],}" ["b"] (Json.Number "9");
  ad7_m "x_nested_array_doc_value" "{\"a\": [[[{\"b\": 1}]]], \"c\": 2}" ["c"] (Json.Number "9");
  ad7_r "r_first_multi" "{\n  \"a\": 1,\n  \"b\": 2,\n  \"c\": 3\n}" ["a"];
  ad7_r "r_mid_multi" "{\n  \"a\": 1,\n  \"b\": 2,\n  \"c\": 3\n}" ["b"];
  ad7_r "r_last_multi" "{\n  \"a\": 1,\n  \"b\": 2,\n  \"c\": 3\n}" ["c"];
  ad7_r "r_only_multi" "{\n  \"a\": 1\n}" ["a"];
  ad7_r "r_only_tc_multi" "{\n  \"a\": 1,\n}" ["a"];
  ad7_r "r_last_tc_multi" "{\n  \"a\": 1,\n  \"b\": 2,\n}" ["b"];
  ad7_r "r_first_same_line" "{\"a\": 1, \"b\": 2, \"c\": 3}" ["a"];
  ad7_r "r_mid_same_line" "{\"a\": 1, \"b\": 2, \"c\": 3}" ["b"];
  ad7_r "r_last_same_line" "{\"a\": 1, \"b\": 2, \"c\": 3}" ["c"];
  ad7_r "r_comment_after_comma_line" "{\n  \"a\": 1, /* keep */\n  \"b\": 2\n}" ["a"];
  ad7_r "r_comment_own_line_before" "{\n  /* keep */\n  \"a\": 1,\n  \"b\": 2\n}" ["a"];
  ad7_r "r_line_comment_after" "{\n  \"a\": 1, // keep\n  \"b\": 2\n}" ["a"];
  ad7_r "r_comment_before_comma" "{\"a\": 1 /*c*/, \"b\": 2}" ["a"];
  ad7_r "r_comment_before_comma_last" "{\"a\": 1, \"b\": 2 /*c*/}" ["b"];
  ad7_r "r_preceding_comma_comment" "{\"a\": 1 /*c*/, \"b\": 2}" ["b"];
  ad7_r "r_crlf" "{\r\n  \"a\": 1,\r\n  \"b\": 2\r\n}" ["a"];
  ad7_r "r_crlf_last" "{\r\n  \"a\": 1,\r\n  \"b\": 2\r\n}" ["b"];
  ad7_r "r_tabs" "{\n\t\"a\": 1,\n\t\"b\": 2\n}" ["a"];
  ad7_r "r_dup_last" "{\"a\": 1, \"b\": 2, \"a\": 3}" ["a"];
  ad7_r "r_dup_multi" "{\n  \"a\": 1,\n  \"a\": 2\n}" ["a"];
  ad7_r "r_esc_key" "{\"a\\\"b\": 1, \"c\": 2}" ["a\"b"];
  ad7_r "r_esc_n_key" "{\"a\\nb\": 1, \"c\": 2}" ["anb"];
  ad7_r "r_empty_key" "{\"\": 1, \"c\": 2}" [""];
  ad7_r "r_nested" "{\"a\": {\"b\": 1, \"c\": 2}}" ["a"; "b"];
  ad7_r "r_nested_absent" "{\"a\": {\"b\": 1}}" ["a"; "zz"];
  ad7_r "r_inter_array" "{\"a\": [1]}" ["a"; "b"];
  ad7_r "r_inter_string" "{\"a\": \"s\"}" ["a"; "b"];
  ad7_r "r_absent_top" "{\"a\": 1}" ["zz"];
  ad7_r "r_value_object_multi" "{\n  \"a\": {\n    \"x\": 1\n  },\n  \"b\": 2\n}" ["a"];
  ad7_r "r_value_array_multi" "{\n  \"a\": [\n    1,\n    2\n  ],\n  \"b\": 2\n}" ["a"];
  ad7_r "r_value_string_braces" "{\"a\": \"},\", \"b\": 2}" ["a"];
  ad7_r "r_no_newline_eof" "{\"a\": 1, \"b\": 2}" ["b"];
  ad7_r "r_trailing_ws_after" "{\"a\": 1}   \n" ["a"];
  ad7_r "r_many_mid" "{\"k0\":0,\"k1\":1,\"k2\":2,\"k3\":3,\"k4\":4,\"k5\":5,\"k6\":6,\"k7\":7,\"k8\":8,\"k9\":9,\"k10\":10,\"k11\":11,\"k12\":12,\"k13\":13,\"k14\":14,\"k15\":15,\"k16\":16,\"k17\":17,\"k18\":18,\"k19\":19,\"k20\":20,\"k21\":21,\"k22\":22,\"k23\":23,\"k24\":24,\"k25\":25,\"k26\":26,\"k27\":27,\"k28\":28,\"k29\":29}" ["k15"];
  ad7_r "err_r_0" "{" ["a"];
  ad7_r "err_r_1" "{\"a\"" ["a"];
  ad7_r "err_r_2" "{\"a\":1" ["a"];
  ad7_r "err_r_3" "[]" ["a"];
  ad7_r "err_r_4" "\"s\"" ["a"];
  ad7_r "err_r_5" "nope" ["a"];
  ad7_r "err_r_6" "" ["a"];
  ad7_r "err_r_7" "{\"a\":1 \"b\":2}" ["a"];
  ad7_r "err_r_8" "{\"a\":}" ["a"];
  ad7_r "err_r_9" "{\"a\": ,}" ["a"];
  ad7_r "err_r_10" "{,}" ["a"];
  ad7_r "err_r_11" "{\"a\"::1}" ["a"];
  ad7_r "err_r_empty_path" "{\"a\":1}" [];
  ad7_r "err_r_nested_malformed" "{\"a\": {\"b\" 1}}" ["a"; "b"];
  ad7_r "x_remove_line_comment_comma_next" "{\n  \"a\": 1 //x\n  , \"b\": 2\n}" ["a"];
  ad7_r "x_remove_only_comments_around" "{\n  /* before */\n  \"a\": 1\n  /* after */\n}" ["a"];
  ad7_r "x_remove_after_array_tc" "{\"a\": [1, 2,], \"b\": 2}" ["b"];
  ad7_r "x_remove_line_comment_close" "{\n  \"a\": 1,\n  \"b\": 2\n  //x\n}" ["b"];
  ad7_fmt "fmt_depth0_arr" 0 (Json.Array [Json.Number "1"; Json.String "x"]);
  ad7_fmt "fmt_depth0_obj" 0 (Json.Object [("a", Json.Number "1")]);
  ad7_fmt "fmt_depth5_arr" 5 (Json.Array [Json.Array [Json.Number "1"]]);
  ad7_fmt "fmt_depth6_obj" 6 (Json.Object [("a", Json.Object [("b", Json.Number "1")])]);
  ad7_fmt "fmt_depth10_scalar" 10 (Json.Number "1.5");
  ad7_fmt "fmt_nested_mix" 2 (Json.Object [("a", Json.Array [Json.Object [("b", Json.Array [Json.Null; Json.Bool true; Json.Bool false])]])]);
  ad7_fmt "fmt_all_bytes_str" 1 (Json.String "\x00\x01\x02\x03\x04\x05\x06\x07\x08\t\n\x0b\x0c\r\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\x1b\x1c\x1d\x1e\x1f !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~\x7f\x80\x81\x82\x83\x84\x85\x86\x87\x88\x89\x8a\x8b\x8c\x8d\x8e\x8f\x90\x91\x92\x93\x94\x95\x96\x97\x98\x99\x9a\x9b\x9c\x9d\x9e\x9f\xa0\xa1\xa2\xa3\xa4\xa5\xa6\xa7\xa8\xa9\xaa\xab\xac\xad\xae\xaf\xb0\xb1\xb2\xb3\xb4\xb5\xb6\xb7\xb8\xb9\xba\xbb\xbc\xbd\xbe\xbf\xc0\xc1\xc2\xc3\xc4\xc5\xc6\xc7\xc8\xc9\xca\xcb\xcc\xcd\xce\xcf\xd0\xd1\xd2\xd3\xd4\xd5\xd6\xd7\xd8\xd9\xda\xdb\xdc\xdd\xde\xdf\xe0\xe1\xe2\xe3\xe4\xe5\xe6\xe7\xe8\xe9\xea\xeb\xec\xed\xee\xef\xf0\xf1\xf2\xf3\xf4\xf5\xf6\xf7\xf8\xf9\xfa\xfb\xfc\xfd\xfe\xff");
  ad7_fmt "fmt_obj_all_byte_key" 1 (Json.Object [("\x01\x02\x03\x04\x05\x06\x07\x08\t\n\x0b\x0c\r\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\x1b\x1c\x1d\x1e\x1f !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~\x7f\x80\x81\x82\x83\x84\x85\x86\x87\x88\x89\x8a\x8b\x8c\x8d\x8e\x8f\x90\x91\x92\x93\x94\x95\x96\x97\x98\x99\x9a\x9b\x9c\x9d\x9e\x9f\xa0\xa1\xa2\xa3\xa4\xa5\xa6\xa7\xa8\xa9\xaa\xab\xac\xad\xae\xaf\xb0\xb1\xb2\xb3\xb4\xb5\xb6\xb7\xb8\xb9\xba\xbb\xbc\xbd\xbe\xbf\xc0\xc1\xc2\xc3\xc4\xc5\xc6\xc7\xc8\xc9\xca\xcb\xcc\xcd\xce\xcf\xd0\xd1\xd2\xd3\xd4\xd5\xd6\xd7\xd8\xd9\xda\xdb\xdc\xdd\xde\xdf\xe0\xe1\xe2\xe3\xe4\xe5\xe6\xe7\xe8\xe9\xea\xeb\xec\xed\xee\xef\xf0\xf1\xf2\xf3\xf4\xf5\xf6\xf7\xf8\xf9\xfa\xfb\xfc\xfd\xfe\xff", Json.Number "1")]);
  ad7_fmt "fmt_num_raws" 1 (Json.Array [Json.Number "0.1"; Json.Number "1e100"; Json.Number "-0"; Json.Number "5e-324"]);
  ad7_fmt "fmt_empty_nested" 3 (Json.Array [Json.Array []; Json.Object []; Json.Array [Json.Object []]]);
  ad7_fmt "fmt_many_fields" 1 (Json.Object [("k0", Json.Number "0"); ("k1", Json.Number "1"); ("k2", Json.Number "2"); ("k3", Json.Number "3"); ("k4", Json.Number "4"); ("k5", Json.Number "5"); ("k6", Json.Number "6"); ("k7", Json.Number "7"); ("k8", Json.Number "8"); ("k9", Json.Number "9"); ("k10", Json.Number "10"); ("k11", Json.Number "11")]);
  ad7_fmt "fmt_deep_arr" 1 (Json.Array [Json.Array [Json.Array [Json.Array [Json.Array [Json.Number "1"]]]]]);
  ad7_fmt "fmt_bool_null" 4 (Json.Array [Json.Bool true; Json.Bool false; Json.Null]);
  ad7_fmt "x_fmt_depth50_arr" 50 (Json.Array [Json.Number "1"]);
  ad7_fmt "x_fmt_depth0_scalar" 0 (Json.String "s");
  ad7_ss "ss_0" "\"a\\\"b\" rest" 0;
  ad7_ss "ss_1" "\"abc" 0;
  ad7_ss "ss_2" "\"\\\"\"" 0;
  ad7_ss "ss_3" "\"\"" 0;
  ad7_ss "ss_4" "\"a\\\\\"" 0;
  ad7_ss "ss_5" "\"\\u00e9\"" 0;
  ad7_ss "ss_6" "x\"a\"" 1;
  ad7_ss "ss_7" "\"a\"" 5;
  ad7_ss "ss_8" "\"a\"" 3;
  ad7_ss "ss_9" "\"a\x00b\"z" 0;
  ad7_ss "ss_10" "\"\\" 0;
  ad7_ss "ss_11" "\"" 0;
  ad7_sk "sk_0" "/*a*/ /*b" 0;
  ad7_sk "sk_1" "//x" 0;
  ad7_sk "sk_2" "/x" 0;
  ad7_sk "sk_3" "/" 0;
  ad7_sk "sk_4" "/**/" 0;
  ad7_sk "sk_5" "/*/" 0;
  ad7_sk "sk_6" "  \t\r\n x" 0;
  ad7_sk "sk_7" "/*a*/x" 5;
  ad7_sk "sk_8" "x /*a*/" 1;
  ad7_sk "sk_9" "//a\n//b\nx" 0;
  ad7_sk "sk_10" "\x0c x" 0;
  ad7_sk "sk_11" "/*\n\n*/x" 0;
  ad7_sv "sv_0" "[}" 0;
  ad7_sv "sv_1" "{]" 0;
  ad7_sv "sv_2" "[[[[" 0;
  ad7_sv "sv_3" "1/2," 0;
  ad7_sv "sv_4" "[1,/*x*/2]" 0;
  ad7_sv "sv_5" "[\"a\\\"b\",2]" 0;
  ad7_sv "sv_6" "{\"a\":1}" 0;
  ad7_sv "sv_7" "\"s\"," 0;
  ad7_sv "sv_8" "truex," 0;
  ad7_sv "sv_9" "-," 0;
  ad7_sv "sv_10" "[1,2]]" 0;
  ad7_sv "sv_11" "{\"a\":[1,2]}x" 0;
  ad7_sv "sv_12" "/*c*/[1]" 0;
  ad7_sv "sv_13" "//c\n[1]" 0;
  ad7_sv "sv_14" "]" 0;
  ad7_sv "sv_15" "}" 0;
  ad7_sv "sv_16" "," 0;
  ad7_sv "sv_17" "" 0;
  ad7_sv "sv_18" "   " 0;
  ad7_sv "sv_19" "[[]]" 0;
  ad7_sv "sv_20" "[{}]" 0;
  ad7_sv "sv_21" "{\"a\": \"}\", \"b\": 1}" 0;
  ad7_sv "sv_22" "123abc " 0;
  ad7_sv "sv_23" "nullx}" 0;
  ad7_sv "sv_off_1" "xx [1,2] yy" 3;
  ad7_sv "sv_off_2" "{\"a\": [1,2]}" 6;
  ad7_sv "sv_off_beyond" "[1]" 99;
  ad7_sp "sp_0" "{\"a\":1,\"a\":2}" 0 "a";
  ad7_sp "sp_1" "{\"a\":{\"b\":1}}" 5 "b";
  ad7_sp "sp_2" "{\"a\":1}" 0 "zz";
  ad7_sp "sp_3" "[]" 0 "a";
  ad7_sp "sp_4" "{\"a\\\"b\":1}" 0 "a\"b";
  ad7_sp "sp_5" "{ /*c*/ \"a\" : /*v*/ 1 }" 0 "a";
  ad7_sp "sp_6" "{\"a\":1}" 99 "a";
  ad7_sp "sp_7" "{\"a\":1} trailing" 0 "a";
  ad7_sp "sp_8" "{\"\":1}" 0 "";
  ad7_sp "sp_9" "{\"a\":}" 0 "a";
  ad7_sp "sp_comment_start" "{\"a\": /*c*/ {\"b\": 1}}" 6 "b";
  ()

let () =
  List.iter
    (fun (doc_idx, path, vidx) ->
      let doc = List.nth docs doc_idx in
      match Jsonc_edit.modify doc path (value_of_idx vidx) with
      | None -> Printf.printf "M %d %s %d -> none\n" doc_idx (path_str path) vidx
      | Some r ->
          Printf.printf "M %d %s %d -> %s\n" doc_idx (path_str path) vidx (esc r))
    modify_cases;
  List.iter
    (fun (doc_idx, path) ->
      let doc = List.nth docs doc_idx in
      match Jsonc_edit.remove doc path with
      | None -> Printf.printf "R %d %s -> none\n" doc_idx (path_str path)
      | Some r -> Printf.printf "R %d %s -> %s\n" doc_idx (path_str path) (esc r))
    remove_cases;
  for depth = 1 to 3 do
    for vidx = 0 to 13 do
      Printf.printf "FMT %d %d -> %s\n" depth vidx
        (esc (Jsonc_edit.format_value depth (value_of_idx vidx)))
    done
  done;
  let scan_string_cases =
    [ ("  /*x*/ {", 0); ("//c\nx", 0); ("/* unclosed", 0);
      ("\"a\\\"b\" rest", 0); ("\"abc", 0); ("x\"a\"", 0) ]
  in
  List.iteri
    (fun i (text, at) ->
      match Jsonc_edit.scan_string text at with
      | None -> Printf.printf "SS %d -> none\n" i
      | Some (v, next) -> Printf.printf "SS %d -> %s@%d\n" i (esc v) next)
    scan_string_cases;
  let skip_cases =
    [ ("  /*x*/ {", 0); ("//c\nx", 0); ("/* unclosed", 0); (" /*a*/ /*b*/ x", 0) ]
  in
  List.iteri
    (fun i (text, at) ->
      Printf.printf "SK %d -> %d\n" i (Jsonc_edit.skip_ws_comments text at))
    skip_cases;
  let scan_value_cases =
    [
      "[1, {\"a\": [2]}] tail"; "{\"a\":1} x"; "123, "; "true}"; "\"s\" ";
      "[1,2"; "  [1]  "; "{\"a\": [1, 2}"; "-1.5e3]"; "null,";
    ]
  in
  List.iteri
    (fun i text -> Printf.printf "SV %d -> %d\n" i (Jsonc_edit.scan_value text 0))
    scan_value_cases;
  let span_cases = [ (3, "a"); (15, "a"); (9, "a"); (12, "a"); (26, "a"); (3, "zz") ] in
  List.iter
    (fun (doc_idx, key) ->
      match Jsonc_edit.find_property_span (List.nth docs doc_idx) 0 key with
      | None -> Printf.printf "SP %d %s -> none\n" doc_idx key
      | Some None -> Printf.printf "SP %d %s -> absent\n" doc_idx key
      | Some (Some (ks, vs, ve)) ->
          Printf.printf "SP %d %s -> %d,%d,%d\n" doc_idx key ks vs ve)
    span_cases

let () = ad7_run ()
