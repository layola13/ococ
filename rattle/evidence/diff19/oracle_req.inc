(* ai_llm_request: scenario fragment, assumes hex/p/po/pj.
   Output lines prefixed req_, mirroring rattle_req.inc.
   Duplicate-key inputs are direct Json.Object constructions
   (first match wins); choice names include quote/backslash/
   control/non-ASCII bytes for the %S error text. *)
let req_run () =
  let module R = Ai_llm_request in
  let req_msg_s (m : R.message) =
    m.role ^ "\n" ^ String.concat "\n" (List.map Json.to_string m.content)
  in
  let req_show label (r : R.request) =
    p (label ^ "_head")
      (String.concat "|"
         [
           r.model_id;
           r.provider;
           r.kind;
           (match r.max_tokens with
            | None -> "None"
            | Some n -> string_of_int n);
           (match r.temperature with
            | None -> "None"
            | Some f -> Printf.sprintf "%016Lx" (Int64.bits_of_float f));
         ]);
    List.iteri (fun i j -> pj (Printf.sprintf "%s_sys_%d" label i) j) r.system;
    List.iteri
      (fun i m -> p (Printf.sprintf "%s_msg_%d" label i) (req_msg_s m))
      r.messages;
    List.iteri
      (fun i t -> pj (Printf.sprintf "%s_tool_%d" label i) (R.tool_entry_to_json t))
      r.tools;
    (match r.tool_choice with
     | None -> Printf.printf "%s_choice None\n" label
     | Some c -> pj (label ^ "_choice") (R.tool_choice_to_json c));
    List.iter
      (fun (k, v) ->
        match v with
        | None -> Printf.printf "%s_%s None\n" label k
        | Some j -> pj (label ^ "_" ^ k) j)
      [
        ("native", r.native);
        ("http", r.http);
        ("model_options", r.model_options);
        ("model_compatibility", r.model_compatibility);
      ]
  in
  p "req_gen_fields" (String.concat "," R.generation_option_fields);
  p "req_gen_count"
    (string_of_int (List.length R.generation_option_fields));
  pj "req_entry_0" (R.tool_entry_to_json (Ai_llm_request.Tool { name = "search"; description = "Search things"; input_schema = Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]; async_ = Some true }));
  pj "req_entry_1" (R.tool_entry_to_json (Ai_llm_request.Tool { name = "search"; description = "Search things"; input_schema = Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]; async_ = Some false }));
  pj "req_entry_2" (R.tool_entry_to_json (Ai_llm_request.Tool { name = ""; description = ""; input_schema = Json.Null; async_ = None }));
  pj "req_entry_3" (R.tool_entry_to_json (Ai_llm_request.Tool { name = "\195\169tool"; description = "desc \"quoted\" \\ \n"; input_schema = Json.Array [Json.Number "1"; Json.String "x"]; async_ = None }));
  pj "req_entry_4" (R.tool_entry_to_json (Ai_llm_request.Namespace { name = "ns"; description = Some "the namespace"; tools = [Ai_llm_request.Tool { name = "a"; description = "da"; input_schema = Json.Object []; async_ = None }] }));
  pj "req_entry_5" (R.tool_entry_to_json (Ai_llm_request.Namespace { name = "ns"; description = None; tools = [] }));
  pj "req_entry_6" (R.tool_entry_to_json (Ai_llm_request.Namespace { name = ""; description = Some ""; tools = [Ai_llm_request.Namespace { name = "x"; description = None; tools = [Ai_llm_request.Namespace { name = "y"; description = Some "yd"; tools = [] }] }] }));
  pj "req_entry_7" (R.tool_entry_to_json (Ai_llm_request.Namespace { name = "root"; description = Some "root ns"; tools = [Ai_llm_request.Tool { name = "search"; description = "Search things"; input_schema = Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]; async_ = Some true }; Ai_llm_request.Namespace { name = "inner"; description = None; tools = [Ai_llm_request.Tool { name = "deep"; description = ""; input_schema = Json.Object []; async_ = Some false }; Ai_llm_request.Namespace { name = "leaf"; description = Some ""; tools = [] }] }; Ai_llm_request.Tool { name = "plain"; description = "p"; input_schema = Json.Null; async_ = None }] }));
  pj "req_of_0" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "tool"); ("name", Json.String "search"); ("description", Json.String "Search"); ("inputSchema", Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]); ("async", Json.Bool true)])));
  pj "req_of_1" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("name", Json.String "root"); ("description", Json.String "r"); ("tools", Json.Array [Json.Object [("type", Json.String "tool"); ("name", Json.String "a"); ("description", Json.String "da"); ("inputSchema", Json.Object []); ("async", Json.Bool false)]; Json.Object [("type", Json.String "namespace"); ("name", Json.String "inner"); ("tools", Json.Array [Json.Object [("name", Json.String "deep")]])]])])));
  pj "req_of_2" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [])));
  pj "req_of_3" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace")])));
  pj "req_of_4" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "tool")])));
  pj "req_of_5" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "Namespace"); ("name", Json.String "n"); ("description", Json.String "d"); ("tools", Json.Array [Json.Object []])])));
  pj "req_of_6" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.Number "3"); ("name", Json.String "n"); ("description", Json.String "d"); ("inputSchema", Json.Array [Json.Number "1"]); ("async", Json.Bool true)])));
  pj "req_of_7" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.Null); ("name", Json.String "n"); ("async", Json.Bool false)])));
  pj "req_of_8" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.Bool true); ("name", Json.String "n")])));
  pj "req_of_9" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("name", Json.String "n"); ("description", Json.String "d"); ("tools", Json.Array [Json.Object []])])));
  pj "req_of_10" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("name", Json.Number "7"); ("description", Json.Bool true); ("tools", Json.String "x")])));
  pj "req_of_11" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("description", Json.Null); ("tools", Json.Array [])])));
  pj "req_of_12" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("tools", Json.Array [Json.String "s"; Json.Number "42"; Json.Null; Json.Array []; Json.Bool true])])));
  pj "req_of_13" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("tools", Json.Object [("name", Json.String "x")])])));
  pj "req_of_14" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("name", Json.Number "7"); ("description", Json.Array []); ("inputSchema", Json.Null); ("async", Json.String "yes")])));
  pj "req_of_15" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("inputSchema", Json.String "schema"); ("async", Json.Number "0")])));
  pj "req_of_16" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("inputSchema", Json.Bool false); ("async", Json.Null)])));
  pj "req_of_17" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "tool"); ("name", Json.String "t"); ("extra", Json.Number "1"); ("tools", Json.Array [Json.Object [("name", Json.String "ignored")]])])));
  pj "req_of_18" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("name", Json.String "ns"); ("inputSchema", Json.Number "9"); ("async", Json.Bool true); ("tools", Json.Array [])])));
  pj "req_of_19" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("type", Json.String "tool"); ("name", Json.String "ns"); ("description", Json.String "d"); ("inputSchema", Json.Number "1"); ("tools", Json.Array [])])));
  pj "req_of_20" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "tool"); ("type", Json.String "namespace"); ("name", Json.String "t"); ("tools", Json.Array [Json.Object []])])));
  pj "req_of_21" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("name", Json.String "first"); ("name", Json.String "second"); ("async", Json.Bool true); ("async", Json.Bool false)])));
  pj "req_of_22" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("async", Json.Bool false); ("async", Json.String "x")])));
  pj "req_of_23" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("async", Json.String "x"); ("async", Json.Bool true)])));
  pj "req_of_24" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("description", Json.Null); ("description", Json.String "d2"); ("tools", Json.Array [])])));
  pj "req_of_25" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("description", Json.String "d1"); ("description", Json.Null); ("tools", Json.Array [])])));
  pj "req_of_26" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("tools", Json.String "x"); ("tools", Json.Array [Json.Object [("name", Json.String "later")]])])));
  pj "req_of_27" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("tools", Json.Array [Json.Object [("name", Json.String "first")]]); ("tools", Json.Array [])])));
  pj "req_of_28" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("inputSchema", Json.Number "1"); ("inputSchema", Json.Number "2")])));
  pj "req_of_29" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("name", Json.Number "7"); ("name", Json.String "later")])));
  pj "req_of_30" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("description", Json.String "d1"); ("description", Json.String "d2")])));
  pj "req_of_31" (R.tool_entry_to_json (R.tool_entry_of_json (Json.String "str")));
  pj "req_of_32" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Number "42")));
  pj "req_of_33" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Null)));
  pj "req_of_34" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Array [Json.Number "1"; Json.Number "2"])));
  pj "req_of_35" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Bool true)));
  pj "req_of_36" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Bool false)));
  pj "req_of_37" (R.tool_entry_to_json (R.tool_entry_of_json (Json.String "")));
  pj "req_of_38" (R.tool_entry_to_json (R.tool_entry_of_json (Json.Object [("type", Json.String "namespace"); ("name", Json.String "\195\169"); ("tools", Json.Array [Json.Object [("name", Json.String "a\"b\\c")]])])));
  pj "req_roundtrip_0" (R.tool_entry_to_json (R.tool_entry_of_json (R.tool_entry_to_json (Ai_llm_request.Tool { name = "search"; description = "Search things"; input_schema = Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]; async_ = Some true }))));
  pj "req_roundtrip_1" (R.tool_entry_to_json (R.tool_entry_of_json (R.tool_entry_to_json (Ai_llm_request.Namespace { name = ""; description = Some ""; tools = [Ai_llm_request.Namespace { name = "x"; description = None; tools = [Ai_llm_request.Namespace { name = "y"; description = Some "yd"; tools = [] }] }] }))));
  pj "req_roundtrip_2" (R.tool_entry_to_json (R.tool_entry_of_json (R.tool_entry_to_json (Ai_llm_request.Namespace { name = "root"; description = Some "root ns"; tools = [Ai_llm_request.Tool { name = "search"; description = "Search things"; input_schema = Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]; async_ = Some true }; Ai_llm_request.Namespace { name = "inner"; description = None; tools = [Ai_llm_request.Tool { name = "deep"; description = ""; input_schema = Json.Object []; async_ = Some false }; Ai_llm_request.Namespace { name = "leaf"; description = Some ""; tools = [] }] }; Ai_llm_request.Tool { name = "plain"; description = "p"; input_schema = Json.Null; async_ = None }] }))));
  (match R.tool_choice_of_string "auto" with
   | Ok c -> p "req_choice_0" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_0" ("Err:" ^ e));
  (match R.tool_choice_of_string "none" with
   | Ok c -> p "req_choice_1" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_1" ("Err:" ^ e));
  (match R.tool_choice_of_string "required" with
   | Ok c -> p "req_choice_2" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_2" ("Err:" ^ e));
  (match R.tool_choice_of_string "Auto" with
   | Ok c -> p "req_choice_3" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_3" ("Err:" ^ e));
  (match R.tool_choice_of_string "AUTO" with
   | Ok c -> p "req_choice_4" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_4" ("Err:" ^ e));
  (match R.tool_choice_of_string " auto" with
   | Ok c -> p "req_choice_5" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_5" ("Err:" ^ e));
  (match R.tool_choice_of_string "auto " with
   | Ok c -> p "req_choice_6" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_6" ("Err:" ^ e));
  (match R.tool_choice_of_string "" with
   | Ok c -> p "req_choice_7" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_7" ("Err:" ^ e));
  (match R.tool_choice_of_string "tool" with
   | Ok c -> p "req_choice_8" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_8" ("Err:" ^ e));
  (match R.tool_choice_of_string "my_tool" with
   | Ok c -> p "req_choice_9" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_9" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\"b" with
   | Ok c -> p "req_choice_10" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_10" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\\b" with
   | Ok c -> p "req_choice_11" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_11" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\nb" with
   | Ok c -> p "req_choice_12" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_12" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\rb" with
   | Ok c -> p "req_choice_13" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_13" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\tb" with
   | Ok c -> p "req_choice_14" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_14" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\008b" with
   | Ok c -> p "req_choice_15" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_15" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\012b" with
   | Ok c -> p "req_choice_16" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_16" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\011b" with
   | Ok c -> p "req_choice_17" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_17" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\127b" with
   | Ok c -> p "req_choice_18" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_18" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\001b" with
   | Ok c -> p "req_choice_19" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_19" ("Err:" ^ e));
  (match R.tool_choice_of_string "a\255b" with
   | Ok c -> p "req_choice_20" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_20" ("Err:" ^ e));
  (match R.tool_choice_of_string "\195\169" with
   | Ok c -> p "req_choice_21" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_21" ("Err:" ^ e));
  (match R.tool_choice_of_string "a b" with
   | Ok c -> p "req_choice_22" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_22" ("Err:" ^ e));
  (match R.tool_choice_of_string "a'b" with
   | Ok c -> p "req_choice_23" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_23" ("Err:" ^ e));
  (match R.tool_choice_of_string "%S" with
   | Ok c -> p "req_choice_24" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_24" ("Err:" ^ e));
  (match R.tool_choice_of_string "{ type: \"tool\" }" with
   | Ok c -> p "req_choice_25" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_25" ("Err:" ^ e));
  (match R.tool_choice_of_string "none\000x" with
   | Ok c -> p "req_choice_26" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_26" ("Err:" ^ e));
  (match R.tool_choice_of_string "required\000" with
   | Ok c -> p "req_choice_27" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_27" ("Err:" ^ e));
  (match R.tool_choice_of_string "\000" with
   | Ok c -> p "req_choice_28" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_28" ("Err:" ^ e));
  (match R.tool_choice_of_string "~" with
   | Ok c -> p "req_choice_29" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_29" ("Err:" ^ e));
  (match R.tool_choice_of_string " " with
   | Ok c -> p "req_choice_30" ("Ok:" ^ Json.to_string (R.tool_choice_to_json c))
   | Error e -> p "req_choice_30" ("Err:" ^ e));
  pj "req_choiceto_0" (R.tool_choice_to_json (Ai_llm_request.Auto));
  pj "req_choiceto_1" (R.tool_choice_to_json (Ai_llm_request.None_choice));
  pj "req_choiceto_2" (R.tool_choice_to_json (Ai_llm_request.Required));
  pj "req_choiceto_3" (R.tool_choice_to_json (Ai_llm_request.Tool_named "search"));
  pj "req_choiceto_4" (R.tool_choice_to_json (Ai_llm_request.Tool_named ""));
  pj "req_choiceto_5" (R.tool_choice_to_json (Ai_llm_request.Tool_named "\195\169 \"x\" \\"));
  pj "req_result_0" (R.tool_result_value (Json.String "hi"));
  pj "req_result_1" (R.tool_result_value (Json.String ""));
  pj "req_result_2" (R.tool_result_value (Json.Number "1"));
  pj "req_result_3" (R.tool_result_value (Json.Null));
  pj "req_result_4" (R.tool_result_value (Json.Bool false));
  pj "req_result_5" (R.tool_result_value (Json.Array [Json.String "x"]));
  pj "req_result_6" (R.tool_result_value (Json.Object [("k", Json.String "v")]));
  pj "req_result_7" (R.tool_result_value ~result_type:"json" (Json.String "hi"));
  pj "req_result_8" (R.tool_result_value ~result_type:"text" (Json.Number "1"));
  pj "req_result_9" (R.tool_result_value ~result_type:"" (Json.String "hi"));
  pj "req_result_10" (R.tool_result_value ~result_type:"error-text" (Json.Null));
  pj "req_result_11" (R.tool_result_value ~result_type:"text" (Json.String "already"));
  pj "req_part_0" (R.tool_result_part ~id:"call_1" ~name:"search" (Json.String "found"));
  pj "req_part_1" (R.tool_result_part ~id:"call_2" ~name:"search" (Json.Object [("hits", Json.Number "3")]));
  pj "req_part_2" (R.tool_result_part ~id:"" ~name:"" (Json.Null));
  pj "req_part_3" (R.tool_result_part ~id:"id" ~name:"tool" ~result_type:"json" (Json.String "typed"));
  pj "req_part_4" (R.tool_result_part ~id:"\195\169" ~name:"t" ~result_type:"" (Json.Array []));
  pj "req_part_5" (R.tool_result_part ~id:"call_3" ~name:"calc" ~result_type:"text" (Json.Number "42"));
  pj "req_text_0" (R.text_part "hello");
  pj "req_text_1" (R.text_part "");
  pj "req_text_2" (R.text_part ~cache:"ephemeral" "cached");
  pj "req_text_3" (R.text_part ~cache:"" "empty cache type");
  pj "req_text_4" (R.text_part ~cache:"5m" "\195\169\226\130\172");
  pj "req_text_5" (R.text_part "line1\nline2 \"q\"");
  p "req_msg_0" (req_msg_s (Ai_llm_request.user_message "hello"));
  p "req_msg_1" (req_msg_s (Ai_llm_request.user_message ""));
  p "req_msg_2" (req_msg_s (Ai_llm_request.assistant_message "hi there"));
  p "req_msg_3" (req_msg_s (Ai_llm_request.assistant_message "\195\169"));
  p "req_msg_4" (req_msg_s (Ai_llm_request.system_message [Ai_llm_request.text_part "be terse"; Ai_llm_request.text_part ~cache:"ephemeral" "ctx"]));
  p "req_msg_5" (req_msg_s (Ai_llm_request.system_message []));
  p "req_msg_6" (req_msg_s (Ai_llm_request.tool_message [Ai_llm_request.tool_result_part ~id:"c1" ~name:"search" (Json.String "found"); Ai_llm_request.tool_result_part ~id:"c2" ~name:"calc" ~result_type:"json" (Json.Number "42")]));
  p "req_msg_7" (req_msg_s (Ai_llm_request.tool_message []));
  p "req_msg_8" (req_msg_s (Ai_llm_request.system_message [(Json.Object [("type", Json.String "image"); ("url", Json.String "x")])]));
  req_show "req_req_none" (Ai_llm_request.make_request ~model_id:"m" ~provider:"p" ());
  req_show "req_req_full" (Ai_llm_request.make_request ~model_id:"gpt-x" ~provider:"openai" ~system:"sys" ~prompt:"hi" ~messages:[Ai_llm_request.user_message "first"; Ai_llm_request.assistant_message "second"] ~tools:[Ai_llm_request.Tool { name = "search"; description = "Search"; input_schema = Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]; async_ = Some true }; Ai_llm_request.Namespace { name = "ns"; description = None; tools = [] }] ~tool_choice:(Ai_llm_request.Tool_named "search") ~max_tokens:(42) ~temperature:(-0.0) ~native:(Json.Number "1") ~http:(Json.String "h") ~model_options:(Json.Bool true) ~model_compatibility:(Json.Null) ());
  req_show "req_req_promptonly" (Ai_llm_request.make_request ~model_id:"" ~provider:"" ~prompt:"" ());
  req_show "req_req_sysonly" (Ai_llm_request.make_request ~model_id:"m" ~provider:"p" ~system:"only system" ~tool_choice:(Ai_llm_request.Auto) ~max_tokens:(0) ~temperature:(0.5) ());
  req_show "req_req_msgonly" (Ai_llm_request.make_request ~model_id:"m2" ~provider:"p2" ~messages:[Ai_llm_request.system_message [Ai_llm_request.text_part "update"]; Ai_llm_request.tool_message [Ai_llm_request.tool_result_part ~id:"c1" ~name:"t" (Json.String "r")]] ~tools:[Ai_llm_request.Namespace { name = "root"; description = Some "root ns"; tools = [Ai_llm_request.Tool { name = "search"; description = "Search things"; input_schema = Json.Object [("type", Json.String "object"); ("properties", Json.Object [("q", Json.Object [("type", Json.String "string")])]); ("required", Json.Array [Json.String "q"])]; async_ = Some true }; Ai_llm_request.Namespace { name = "inner"; description = None; tools = [Ai_llm_request.Tool { name = "deep"; description = ""; input_schema = Json.Object []; async_ = Some false }; Ai_llm_request.Namespace { name = "leaf"; description = Some ""; tools = [] }] }; Ai_llm_request.Tool { name = "plain"; description = "p"; input_schema = Json.Null; async_ = None }] }] ~tool_choice:(Ai_llm_request.None_choice) ~temperature:(2.0) ~native:(Json.Null) ());
  req_show "req_req_order" (Ai_llm_request.make_request ~model_id:"m" ~provider:"p" ~system:"" ~prompt:"last" ~messages:[Ai_llm_request.user_message "a"; Ai_llm_request.user_message "b"] ~tool_choice:(Ai_llm_request.Required) ~max_tokens:(-5) ~temperature:(-1.25) ~model_compatibility:(Json.Object [("x", Json.Number "1")]) ());
  req_show "req_req_big" (Ai_llm_request.make_request ~model_id:"m" ~provider:"p" ~prompt:"x" ~tool_choice:(Ai_llm_request.Tool_named "") ~max_tokens:(4611686018427387903) ~temperature:(1e300) ~http:(Json.Object [("headers", Json.Object [("a", Json.String "b")])]) ());
  req_show "req_req_tempneg" (Ai_llm_request.make_request ~model_id:"m" ~provider:"p" ~max_tokens:(1) ~temperature:(-0.5) ())
