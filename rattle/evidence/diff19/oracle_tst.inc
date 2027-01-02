(* ai_tool_stream (full) + ai_core parse_partial subset:
   scenario fragment, assumes hex/p/po/pj. Output lines
   prefixed tst_. Oracle substitutes in diff19: ai_core.ml
   verbatim extract lib/ai_core.ml:162-482, json.ml and
   ai_tool_stream.ml copied. Parse errors are rendered
   with the same exception-name prefix the Rattle port
   carries in its Err channel. *)
let tst_run () =
  let module T = Ai_tool_stream in
  let tst_pp allow input =
    match
      (try Ok (Ai_core.parse_partial ~allow input)
       with
       | Failure m -> Error ("Failure: " ^ m)
       | Ai_core.Partial_json m -> Error ("Partial_json: " ^ m)
       | Ai_core.Malformed_json m -> Error ("Malformed_json: " ^ m)
       | Invalid_argument m ->
           Error (Printf.sprintf "Invalid_argument(%S)" m))
    with
    | Ok j -> "Ok " ^ Json.to_string j
    | Error m -> "Err " ^ m
  in
  let tst_state_s st =
    String.concat ";"
      (List.map
         (fun (k, (e : T.entry)) ->
           Printf.sprintf "%s=%s/%s/%s/%b" (hex k) (hex e.id)
             (hex e.name) (hex e.text) e.provider_executed)
         st)
  in
  let tst_events_s es =
    String.concat "|" (List.map (fun e -> Json.to_string (T.event_to_json e)) es)
  in
  let tst_res_s = function
    | Ok (st, es) ->
        Printf.sprintf "Ok [%s] [%s]" (tst_state_s st) (tst_events_s es)
    | Error m -> "Error " ^ m
  in
  let tst_partial_cases = [ ""; "  \009\010"; "\011\012"; "\012"; "{\"a\":1}"; "{\"a\":"; "{\"a\""; "{\"ab"; "{"; "{\"a\":1,"; "{\"a\":1,\"b\""; "{\"a\":1,\"a\":2}"; "{\"a\":1,\"a\":"; "{\"a\":{\"b\":[1,2"; "[1,2,"; "["; "[\"ab"; "\"abc"; "\"ab\\"; "\"ab\\n"; "\"a\\q\""; "\"a\\q"; "\"a\001b\""; "\"a\001b"; "\"a\\u12"; "\"a\\uzzzz\""; "\"a\\u0041"; "42"; "1e"; "1e+"; "1."; "-"; "-1e"; "12x"; "true"; "tru"; "t"; "fals"; "nul"; "Infinity"; "Infinit"; "I"; "-Infinity"; "-Infinit"; "-I"; "NaN"; "Na"; "xyz"; "@"; "{\"a\":@}"; "[@]"; "[1e"; "[1e,2]"; "{\"a\":1e}"; "{\"a\":-}"; "[-"; "{\"a\":1} junk"; "1 2"; "{\"a\" 1}"; "{\"a\":1 \"b\":2}"; "[1 2]"; "{a:1}"; "'abc'"; "{\"a\":1 /*x*/}"; "{\"a\":1,}"; "\239\187\191{\"a\":1}"; "  {\"a\" : [ true , null ] }  "; "[[[["; "\"ab\\\\"; "\"ab\\\""; "{\"a\\"; "[tru"; "[Infinit"; "{\"a\":tru}"; "1e5"; "01"; "+1"; ".5"; "[1] junk"; "true junk"; "[tru]"; "1E"; "[1E"; "{\"a\":tru"; "{\"a\":1,\"b\":2,\"a\":3,\"c\":"; "{\"a\":1,\"b\":2,\"a\":"; "[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[["; "{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":{\"a\":"; "\"\\ud83d\\ude00"; "\"\\ud83d"; "[true,false,null"; "{\"a\":[1,{\"b\":\"c"; "3.14"; "-0.5e-2"; "[1e999"; "1e999"; "\"a/b\""; "{\"\":1"; "[]"; "{}"; "[[]"; "{\"a\":{}}"; "nullx"; "truex"; "Infinityx"; "NaNx"; "-Infinityx"; "[nullx]"; "{\"a\":nullx}" ] in
  let tst_allow_inputs = [ "\"abc"; "1e"; "[1,"; "{\"a\":"; "nul"; "tru"; "Na"; "Infinit"; "-Infinit"; "[\"ab"; "{\"a\":\"b"; "[1e"; "{\"a\":1e"; "{\"a\":tru"; "{\"a\""; "[tru"; "{\"a\":1,\"b\"" ] in
  let tst_repair_cases = [ "{\"a\":1}"; "\"a\\q\""; "\"a\001\031b\""; "\"\\u0041\""; "\"\\u041\""; "\"\\uzzzz\""; "\"ab\\"; "a\\qb"; "a\001b"; "\"\\\"\\\\\\/\\b\\f\\n\\r\\t\""; "\"a\" \\q \"b\\q\""; "\"\\u004\""; "\"\\u0041x\""; "\"\""; "\""; "\\"; "\"\127\""; "\"a\195\169b\"" ] in
  let tst_partial_input_cases = [ ""; "  \009\010"; "\011\012"; "{\"a\":1}"; "{\"a\":"; "[1,2"; "\"ab"; "42"; "1e"; "tru"; "Infinity"; "Inf"; "NaN"; "{\"a\":\"x\\qy\"}"; "@@@"; "-"; "{\"a\":{\"b\":[true"; "["; "{"; "nul"; "-Inf"; "\"a\001b"; "{\"a\":1} junk" ] in
  List.iteri
    (fun i s ->
      p (Printf.sprintf "tst_pp_%d" i) (tst_pp Ai_core.Allow.all s))
    tst_partial_cases;
  let tst_masks =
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
      ("all_but_num", Ai_core.Allow.all land lnot Ai_core.Allow.num);
      ("all_but_arr", Ai_core.Allow.all land lnot Ai_core.Allow.arr);
      ("all_but_obj", Ai_core.Allow.all land lnot Ai_core.Allow.obj);
      ("str_obj", Ai_core.Allow.str lor Ai_core.Allow.obj);
      ("arr_str", Ai_core.Allow.arr lor Ai_core.Allow.str);
    ]
  in
  List.iter
    (fun (mn, m) ->
      p ("tst_allowval_" ^ mn) (string_of_int m);
      List.iteri
        (fun i s ->
          p (Printf.sprintf "tst_allow_%s_%d" mn i) (tst_pp m s))
        tst_allow_inputs)
    tst_masks;
  List.iteri
    (fun i s ->
      p (Printf.sprintf "tst_repair_%d" i) (Ai_core.repair_json s))
    tst_repair_cases;
  (* event_to_json: five forms, providerExecuted both ways *)
  let tst_events =
    [
      T.Input_start { id = "i1"; name = "read" };
      T.Input_delta
        {
          id = "i\001";
          name = "re\"ad";
          text = "{\"a\"";
          input = Json.Object [ ("a", Json.Array [ Json.Number "1.50" ]) ];
        };
      T.Input_end { id = ""; name = "" };
      T.Input_error { id = "i1"; name = "read"; raw = "{bad\255" };
      T.Call
        {
          id = "i1";
          name = "read";
          input = Json.Object [ ("a", Json.Number "1") ];
          provider_executed = false;
        };
      T.Call
        {
          id = "i1";
          name = "read";
          input = Json.Object [];
          provider_executed = true;
        };
      T.Call
        {
          id = "i2";
          name = "w";
          input = Json.String "scalar";
          provider_executed = true;
        };
    ]
  in
  List.iteri
    (fun i e ->
      pj (Printf.sprintf "tst_ev_%d" i) (T.event_to_json e))
    tst_events;
  List.iteri
    (fun i s ->
      pj (Printf.sprintf "tst_partial_input_%d" i) (T.partial_input s))
    tst_partial_input_cases;
  (* start / replace: replacement keeps position *)
  let tst_st0 = T.empty in
  let tst_st1 = T.start tst_st0 "k1" ~id:"i1" ~name:"read" () in
  let tst_st2 =
    T.start tst_st1 "k2" ~id:"i2" ~name:"write" ~input:"{\"x\"" ()
  in
  let tst_st3 =
    T.start tst_st2 "k1" ~id:"i1b" ~name:"read2" ~input:"{}"
      ~provider_executed:true ()
  in
  p "tst_start_0" (tst_state_s tst_st0);
  p "tst_start_1" (tst_state_s tst_st1);
  p "tst_start_2" (tst_state_s tst_st2);
  p "tst_start_3" (tst_state_s tst_st3);
  let tst_dup : T.state =
    [
      ("k", { T.id = "a"; name = "n1"; text = "1"; provider_executed = false });
      ("k", { T.id = "b"; name = "n2"; text = "2"; provider_executed = true });
      ("z", { T.id = "c"; name = "n3"; text = "3"; provider_executed = false });
    ]
  in
  p "tst_replace_dup"
    (tst_state_s
       (T.replace tst_dup "k"
          { T.id = "x"; name = "nx"; text = "9"; provider_executed = false }));
  p "tst_replace_new"
    (tst_state_s
       (T.replace tst_dup "new"
          { T.id = "x"; name = "nx"; text = "9"; provider_executed = true }));
  (* append_or_start *)
  let tst_delta id name text : T.delta =
    { d_id = id; d_name = name; d_text = text }
  in
  p "tst_aos_new"
    (tst_res_s
       (T.append_or_start ~adapter:() tst_st3 "k3"
          (tst_delta (Some "i3") (Some "edit") "{\"p\":")
          ~missing:"MISS"));
  p "tst_aos_new_full"
    (tst_res_s
       (T.append_or_start ~adapter:() tst_st3 "k3"
          (tst_delta (Some "i3") (Some "edit") "{\"p\":1}")
          ~missing:"MISS"));
  p "tst_aos_existing"
    (tst_res_s
       (T.append_or_start ~adapter:() tst_st3 "k2"
          (tst_delta (Some "ZZ") (Some "ZZ") "1}")
          ~missing:"MISS"));
  p "tst_aos_existing_noident"
    (tst_res_s
       (T.append_or_start ~adapter:() tst_st3 "k2"
          (tst_delta None None "1}")
          ~missing:"MISS"));
  p "tst_aos_dup_first"
    (tst_res_s
       (T.append_or_start ~adapter:() tst_dup "k"
          (tst_delta None None "!")
          ~missing:"MISS"));
  List.iteri
    (fun i d ->
      p
        (Printf.sprintf "tst_aos_missing_%d" i)
        (tst_res_s
           (T.append_or_start ~adapter:() tst_st3 "new" d ~missing:"MISS")))
    [
      tst_delta None (Some "n") "x";
      tst_delta (Some "i") None "x";
      tst_delta None None "x";
      tst_delta (Some "") (Some "n") "x";
      tst_delta (Some "i") (Some "") "x";
      tst_delta (Some "") (Some "") "";
    ];
  p "tst_aos_missing_int"
    (match
       T.append_or_start ~adapter:() tst_st3 "new"
         (tst_delta None None "x") ~missing:42
     with
     | Ok _ -> "Ok"
     | Error n -> "Error " ^ string_of_int n);
  (* append_existing *)
  p "tst_ae_missing"
    (tst_res_s
       (T.append_existing ~adapter:() tst_st3 "nope" "x" ~missing:"MISS2"));
  p "tst_ae_ok"
    (tst_res_s
       (T.append_existing ~adapter:() tst_st3 "k2" "1}" ~missing:"MISS2"));
  p "tst_ae_empty_text"
    (tst_res_s
       (T.append_existing ~adapter:() tst_st3 "k2" "" ~missing:"MISS2"));
  (* finish *)
  let tst_mk entries =
    List.fold_left
      (fun st (k, id, name, text, prov) ->
        T.start st k ~id ~name ~input:text ~provider_executed:prov ())
      T.empty entries
  in
  let tst_fin label st key final =
    p label (tst_res_s (T.finish ~adapter:() st key ?final ()))
  in
  tst_fin "tst_fin_ok"
    (tst_mk [ ("a", "i1", "read", "{\"x\":1}", false); ("b", "i2", "w", "{}", false) ])
    "a" None;
  tst_fin "tst_fin_middle"
    (tst_mk
       [
         ("a", "i1", "read", "{}", false);
         ("b", "i2", "write", "{\"x\":2}", false);
         ("c", "i3", "edit", "{}", false);
       ])
    "b" None;
  tst_fin "tst_fin_final_override"
    (tst_mk [ ("a", "i1", "read", "{\"x\":", false) ]) "a"
    (Some "{\"y\":2}");
  tst_fin "tst_fin_final_empty"
    (tst_mk [ ("a", "i1", "read", "{\"x\":1}", false) ]) "a" (Some "");
  tst_fin "tst_fin_final_blank"
    (tst_mk [ ("a", "i1", "read", "{\"x\":1}", false) ]) "a"
    (Some " \012 ");
  tst_fin "tst_fin_final_vt"
    (tst_mk [ ("a", "i1", "read", "{\"x\":1}", false) ]) "a"
    (Some " \011 ");
  tst_fin "tst_fin_empty_text" (tst_mk [ ("a", "i1", "read", "", false) ]) "a" None;
  tst_fin "tst_fin_bad_local" (tst_mk [ ("a", "i1", "read", "{bad", false) ]) "a" None;
  tst_fin "tst_fin_bad_prov" (tst_mk [ ("a", "i1", "read", "{bad", true) ]) "a" None;
  tst_fin "tst_fin_bad_final_prov"
    (tst_mk [ ("a", "i1", "read", "{}", true) ]) "a" (Some "nope");
  tst_fin "tst_fin_bad_final_local"
    (tst_mk [ ("a", "i1", "read", "{}", false) ]) "a" (Some "nope");
  tst_fin "tst_fin_missing" (tst_mk [ ("a", "i1", "read", "{}", false) ]) "zz" None;
  tst_fin "tst_fin_missing_empty" T.empty "zz" None;
  tst_fin "tst_fin_scalar" (tst_mk [ ("a", "i1", "read", "42", false) ]) "a" None;
  tst_fin "tst_fin_jsonc"
    (tst_mk [ ("a", "i1", "read", "{\"x\":1,}", false) ]) "a" None;
  tst_fin "tst_fin_dup" tst_dup "k" None;
  p "tst_fin_entry_direct"
    (match
       T.finish_entry
         { T.id = "i9"; name = "tool"; text = "[1,2]"; provider_executed = true }
         None
     with
     | Ok es -> "Ok [" ^ tst_events_s es ^ "]"
     | Error m -> "Error " ^ m);
  (* finish_all *)
  let tst_fall label st =
    p label (tst_res_s (T.finish_all ~adapter:() st))
  in
  tst_fall "tst_fall_empty" T.empty;
  tst_fall "tst_fall_order"
    (tst_mk
       [
         ("a", "i1", "read", "{\"x\":1}", false);
         ("b", "i2", "write", "{bad", false);
         ("c", "i3", "edit", "{}", true);
       ]);
  tst_fall "tst_fall_prov_bad"
    (tst_mk
       [
         ("a", "i1", "read", "{}", false);
         ("b", "i2", "write", "{bad", true);
         ("c", "i3", "edit", "{}", false);
       ]);
  tst_fall "tst_fall_prov_bad_first"
    (tst_mk [ ("a", "i1", "read", "{bad", true); ("b", "i2", "w", "{}", false) ]);
  tst_fall "tst_fall_all_local_bad"
    (tst_mk [ ("a", "i1", "read", "{bad", false); ("b", "i2", "w", "nope", false) ]);
  tst_fall "tst_fall_dup" tst_dup
