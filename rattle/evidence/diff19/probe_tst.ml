(* Probe oracle semantics for slice19: ai_tool_stream +
   ai_core parse_partial subset. Prints readable results. *)
let show label s =
  let esc =
    String.concat ""
      (List.init (String.length s) (fun i ->
           let c = s.[i] in
           if c >= ' ' && c <= '~' && c <> '\\' then String.make 1 c
           else Printf.sprintf "\\x%02x" (Char.code c)))
  in
  Printf.printf "%s [%s]\n" label esc

let pp label input =
  match
    (try Ok (Ai_core.parse_partial input)
     with
     | Failure m -> Error ("Failure:" ^ m)
     | Ai_core.Partial_json m -> Error ("Partial:" ^ m)
     | Ai_core.Malformed_json m -> Error ("Malformed:" ^ m)
     | e -> Error ("Other:" ^ Printexc.to_string e))
  with
  | Ok j -> show label ("Ok " ^ Json.to_string j)
  | Error m -> show label ("Err " ^ m)

let ppa label allow input =
  match
    (try Ok (Ai_core.parse_partial ~allow input)
     with
     | Failure m -> Error ("Failure:" ^ m)
     | Ai_core.Partial_json m -> Error ("Partial:" ^ m)
     | Ai_core.Malformed_json m -> Error ("Malformed:" ^ m)
     | e -> Error ("Other:" ^ Printexc.to_string e))
  with
  | Ok j -> show label ("Ok " ^ Json.to_string j)
  | Error m -> show label ("Err " ^ m)

let () =
  Printf.printf "allow str=%d num=%d arr=%d obj=%d null=%d bool=%d nan=%d inf=%d neginf=%d inf2=%d special=%d atom=%d coll=%d all=%d\n"
    Ai_core.Allow.str Ai_core.Allow.num Ai_core.Allow.arr
    Ai_core.Allow.obj Ai_core.Allow.null Ai_core.Allow.bool
    Ai_core.Allow.nan Ai_core.Allow.infinity
    Ai_core.Allow.neg_infinity Ai_core.Allow.inf
    Ai_core.Allow.special Ai_core.Allow.atom
    Ai_core.Allow.collection Ai_core.Allow.all;
  (* trim semantics *)
  show "trim_vt_ff" (String.trim "\011\012 x \011\012");
  show "trim_nbsp" (String.trim "\194\160x");
  (* parse_partial basics *)
  List.iter
    (fun (l, s) -> pp l s)
    [
      ("empty", "");
      ("spaces", "  \t\n");
      ("vt_only", "\011");
      ("ff_only", "\012");
      ("obj_full", "{\"a\":1}");
      ("obj_trunc_val", "{\"a\":");
      ("obj_trunc_key", "{\"a\"");
      ("obj_trunc_midkey", "{\"ab");
      ("obj_empty_open", "{");
      ("obj_comma", "{\"a\":1,");
      ("obj_comma_key", "{\"a\":1,\"b\"");
      ("obj_dup", "{\"a\":1,\"a\":2}");
      ("obj_dup_trunc", "{\"a\":1,\"a\":");
      ("obj_nested_trunc", "{\"a\":{\"b\":[1,2");
      ("arr_trunc", "[1,2,");
      ("arr_open", "[");
      ("arr_str_trunc", "[\"ab");
      ("str_trunc", "\"abc");
      ("str_esc_trunc", "\"ab\\");
      ("str_esc_n", "\"ab\\n");
      ("str_bad_esc", "\"a\\q\"");
      ("str_bad_esc_trunc", "\"a\\q");
      ("str_ctrl", "\"a\001b\"");
      ("str_ctrl_trunc", "\"a\001b");
      ("str_u_trunc", "\"a\\u12");
      ("str_u_bad", "\"a\\uzzzz\"");
      ("str_u_ok_trunc", "\"a\\u0041");
      ("num", "42");
      ("num_trunc_e", "1e");
      ("num_trunc_eplus", "1e+");
      ("num_dot", "1.");
      ("num_minus", "-");
      ("num_neg_e", "-1e");
      ("num_garbage", "12x");
      ("true_full", "true");
      ("true_pref", "tru");
      ("true_pref_t", "t");
      ("false_pref", "fals");
      ("null_pref", "nul");
      ("inf_full", "Infinity");
      ("inf_pref", "Infinit");
      ("inf_pref_i", "I");
      ("neginf_full", "-Infinity");
      ("neginf_pref", "-Infinit");
      ("neginf_dash", "-I");
      ("nan_full", "NaN");
      ("nan_pref", "Na");
      ("garbage", "xyz");
      ("garbage_at", "@");
      ("obj_garbage_val", "{\"a\":@}");
      ("arr_garbage", "[@]");
      ("arr_num_e", "[1e");
      ("arr_num_e_comma", "[1e,2]");
      ("obj_num_e", "{\"a\":1e}");
      ("obj_num_minus", "{\"a\":-}");
      ("arr_minus", "[-");
      ("trailing", "{\"a\":1} junk");
      ("two_vals", "1 2");
      ("obj_no_colon", "{\"a\" 1}");
      ("obj_no_comma", "{\"a\":1 \"b\":2}");
      ("arr_no_comma", "[1 2]");
      ("obj_unquoted_key", "{a:1}");
      ("single_quote", "'abc'");
      ("comment", "{\"a\":1 /*x*/}");
      ("trailing_comma", "{\"a\":1,}");
      ("bom", "\239\187\191{\"a\":1}");
      ("ws_around", "  {\"a\" : [ true , null ] }  ");
      ("deep_trunc", "[[[[");
      ("str_backslash_end2", "\"ab\\\\");
      ("str_esc_quote_trunc", "\"ab\\\"");
      ("obj_key_esc_trunc", "{\"a\\");
      ("arr_true_pref", "[tru");
      ("arr_inf_pref", "[Infinit");
      ("obj_bool_pref", "{\"a\":tru}");
      ("num_exp_full", "1e5");
      ("num_leading_zero", "01");
      ("plus_num", "+1");
      ("dot_num", ".5");
    ];
  (* allow masks *)
  let masks =
    [
      ("none", 0);
      ("str", Ai_core.Allow.str);
      ("num", Ai_core.Allow.num);
      ("arr", Ai_core.Allow.arr);
      ("obj", Ai_core.Allow.obj);
      ("null", Ai_core.Allow.null);
      ("bool", Ai_core.Allow.bool);
      ("nan", Ai_core.Allow.nan);
      ("infinity", Ai_core.Allow.infinity);
      ("neg_infinity", Ai_core.Allow.neg_infinity);
      ("inf", Ai_core.Allow.inf);
      ("special", Ai_core.Allow.special);
      ("atom", Ai_core.Allow.atom);
      ("collection", Ai_core.Allow.collection);
      ("all", Ai_core.Allow.all);
      ("all_but_str", Ai_core.Allow.all land lnot Ai_core.Allow.str);
      ("all_but_obj", Ai_core.Allow.all land lnot Ai_core.Allow.obj);
      ("all_but_arr", Ai_core.Allow.all land lnot Ai_core.Allow.arr);
      ("all_but_num", Ai_core.Allow.all land lnot Ai_core.Allow.num);
    ]
  in
  let inputs =
    [
      "\"abc"; "1e"; "[1,"; "{\"a\":"; "nul"; "tru"; "Na"; "Infinit";
      "-Infinit"; "[\"ab"; "{\"a\":\"b"; "[1e"; "{\"a\":1e";
    ]
  in
  List.iter
    (fun (mn, m) ->
      List.iteri
        (fun i s -> ppa (Printf.sprintf "allow_%s_%d" mn i) m s)
        inputs)
    masks;
  (* repair_json direct *)
  List.iter
    (fun (l, s) -> show ("repair_" ^ l) (Ai_core.repair_json s))
    [
      ("plain", "{\"a\":1}");
      ("bad_esc", "\"a\\q\"");
      ("ctrl", "\"a\001\031b\"");
      ("u_ok", "\"\\u0041\"");
      ("u_short", "\"\\u041\"");
      ("u_bad", "\"\\uzzzz\"");
      ("trail_bs", "\"ab\\");
      ("outside_bs", "a\\qb");
      ("outside_ctrl", "a\001b");
      ("esc_all", "\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"");
      ("quote_toggle", "\"a\" \\q \"b\\q\"");
    ];
  (* tool stream *)
  let module T = Ai_tool_stream in
  let evs es =
    String.concat " | "
      (List.map (fun e -> Json.to_string (T.event_to_json e)) es)
  in
  let st_s st =
    String.concat ","
      (List.map
         (fun (k, (e : T.entry)) ->
           Printf.sprintf "%s:%s/%s/%S/%b" k e.id e.name e.text
             e.provider_executed)
         st)
  in
  show "ev_start"
    (Json.to_string
       (T.event_to_json (T.Input_start { id = "i1"; name = "read" })));
  show "ev_delta"
    (Json.to_string
       (T.event_to_json
          (T.Input_delta
             { id = "i1"; name = "read"; text = "{\"a\""; input = Json.Object [] })));
  show "ev_end"
    (Json.to_string
       (T.event_to_json (T.Input_end { id = "i1"; name = "read" })));
  show "ev_error"
    (Json.to_string
       (T.event_to_json
          (T.Input_error { id = "i1"; name = "read"; raw = "{bad" })));
  show "ev_call_local"
    (Json.to_string
       (T.event_to_json
          (T.Call
             {
               id = "i1";
               name = "read";
               input = Json.Object [ ("a", Json.Number "1") ];
               provider_executed = false;
             })));
  show "ev_call_prov"
    (Json.to_string
       (T.event_to_json
          (T.Call
             {
               id = "i1";
               name = "read";
               input = Json.Object [];
               provider_executed = true;
             })));
  List.iter
    (fun (l, s) -> show ("partial_" ^ l) (Json.to_string (T.partial_input s)))
    [
      ("empty", ""); ("blank", "  \t\n"); ("vt", "\011\012");
      ("full", "{\"a\":1}"); ("trunc", "{\"a\":"); ("arr", "[1,2");
      ("str", "\"ab"); ("num", "42"); ("num_e", "1e");
      ("true_pref", "tru"); ("inf", "Infinity"); ("inf_pref", "Inf");
      ("nan", "NaN"); ("repair", "{\"a\":\"x\\qy\"}");
      ("garbage", "@@@"); ("minus", "-");
    ];
  let st0 = T.empty in
  let st1 = T.start st0 "k1" ~id:"i1" ~name:"read" () in
  let st2 = T.start st1 "k2" ~id:"i2" ~name:"write" ~input:"{\"x\"" () in
  let st3 =
    T.start st2 "k1" ~id:"i1b" ~name:"read2" ~input:"{}"
      ~provider_executed:true ()
  in
  show "start_seq" (st_s st3);
  let delta id name text : T.delta = { d_id = id; d_name = name; d_text = text } in
  (match
     T.append_or_start ~adapter:() st3 "k3"
       (delta (Some "i3") (Some "edit") "{\"p\":")
       ~missing:"MISS"
   with
   | Ok (st, es) -> show "aos_new" (st_s st ^ " || " ^ evs es)
   | Error m -> show "aos_new" ("Error " ^ m));
  (match
     T.append_or_start ~adapter:() st3 "k2"
       (delta (Some "ZZ") (Some "ZZ") "1}")
       ~missing:"MISS"
   with
   | Ok (st, es) -> show "aos_existing" (st_s st ^ " || " ^ evs es)
   | Error m -> show "aos_existing" ("Error " ^ m));
  List.iter
    (fun (l, d) ->
      match T.append_or_start ~adapter:() st3 "new" d ~missing:"MISS" with
      | Ok (st, es) -> show ("aos_" ^ l) (st_s st ^ " || " ^ evs es)
      | Error m -> show ("aos_" ^ l) ("Error " ^ m))
    [
      ("none_id", delta None (Some "n") "x");
      ("none_name", delta (Some "i") None "x");
      ("none_both", delta None None "x");
      ("empty_id", delta (Some "") (Some "n") "x");
      ("empty_name", delta (Some "i") (Some "") "x");
    ];
  (match T.append_existing ~adapter:() st3 "nope" "x" ~missing:"MISS2" with
   | Ok (st, es) -> show "ae_missing" (st_s st ^ " || " ^ evs es)
   | Error m -> show "ae_missing" ("Error " ^ m));
  (match T.append_existing ~adapter:() st3 "k2" "1}" ~missing:"MISS2" with
   | Ok (st, es) -> show "ae_ok" (st_s st ^ " || " ^ evs es)
   | Error m -> show "ae_ok" ("Error " ^ m));
  (* finish variants *)
  let mk entries =
    List.fold_left
      (fun st (k, id, name, text, prov) ->
        T.start st k ~id ~name ~input:text ~provider_executed:prov ())
      T.empty entries
  in
  let fin label st key final =
    match T.finish ~adapter:() st key ?final () with
    | Ok (st', es) -> show label (st_s st' ^ " || " ^ evs es)
    | Error m -> show label ("Error " ^ m)
  in
  fin "fin_ok"
    (mk [ ("a", "i1", "read", "{\"x\":1}", false); ("b", "i2", "w", "{}", false) ])
    "a" None;
  fin "fin_final_override"
    (mk [ ("a", "i1", "read", "{\"x\":", false) ]) "a"
    (Some "{\"y\":2}");
  fin "fin_final_empty" (mk [ ("a", "i1", "read", "{\"x\":1}", false) ]) "a"
    (Some "");
  fin "fin_final_blank" (mk [ ("a", "i1", "read", "{\"x\":1}", false) ]) "a"
    (Some " \011 ");
  fin "fin_empty_text" (mk [ ("a", "i1", "read", "", false) ]) "a" None;
  fin "fin_bad_local" (mk [ ("a", "i1", "read", "{bad", false) ]) "a" None;
  fin "fin_bad_prov" (mk [ ("a", "i1", "read", "{bad", true) ]) "a" None;
  fin "fin_bad_final_prov"
    (mk [ ("a", "i1", "read", "{}", true) ]) "a" (Some "nope");
  fin "fin_missing" (mk [ ("a", "i1", "read", "{}", false) ]) "zz" None;
  fin "fin_scalar" (mk [ ("a", "i1", "read", "42", false) ]) "a" None;
  fin "fin_jsonc" (mk [ ("a", "i1", "read", "{\"x\":1,}", false) ]) "a" None;
  let fall label st =
    match T.finish_all ~adapter:() st with
    | Ok (st', es) -> show label (st_s st' ^ " || " ^ evs es)
    | Error m -> show label ("Error " ^ m)
  in
  fall "fall_empty" T.empty;
  fall "fall_order"
    (mk
       [
         ("a", "i1", "read", "{\"x\":1}", false);
         ("b", "i2", "write", "{bad", false);
         ("c", "i3", "edit", "{}", true);
       ]);
  fall "fall_prov_bad"
    (mk
       [
         ("a", "i1", "read", "{}", false);
         ("b", "i2", "write", "{bad", true);
         ("c", "i3", "edit", "{}", false);
       ]);
  fall "fall_prov_bad_first"
    (mk [ ("a", "i1", "read", "{bad", true); ("b", "i2", "w", "{}", false) ])
