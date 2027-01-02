(* mcp_resilience + Mcp type subset: scenario fragment,
   assumes hex/p/po/pj. Output lines prefixed mcp_,
   mirroring rattle_mcp.inc. Same table as probe_mcp.ml.
   Oracle substitutes in this directory: json.ml and
   mcp_resilience.ml verbatim; mcp.ml verbatim extracts
   (lib/mcp.ml 46-106, 267-270, 779-789, 1995-2002,
   2012-2063); provider_bedrock.ml extract 47-176;
   kv.ml extract 7-60 (prefix_end); sqlite_store.ml
   extract hex_encode/sql_text + capture stubs for
   now_ms/exec. Compile order: json mcp provider_bedrock
   kv sqlite_store mcp_resilience, then main including
   this fragment. *)
let mcp_run () =
  let module R = Mcp_resilience in
  let pi label n = Printf.printf "%s %d\n" label n in
  let pb label b = Printf.printf "%s %b\n" label b in
  let js s = Json.String s in
  let jn s = Json.Number s in
  let jb b = Json.Bool b in
  let jobj fields = Json.Object fields in
  let jarr items = Json.Array items in
  let retry failures retry_at : R.retry = { R.failures; retry_at } in
  let show_retry label = function
    | None -> Printf.printf "%s None\n" label
    | Some r ->
        pi (label ^ ".failures") r.R.failures;
        pi (label ^ ".retry_at") r.R.retry_at
  in
  (* ---- constants ---- *)
  pi "mcp_const_backoff" R.backoff_ms;
  pi "mcp_const_max_backoff" R.max_backoff_ms;
  pi "mcp_const_cold_backoff" R.cold_start_backoff_ms;
  pi "mcp_const_cold_retries" R.cold_start_retries;
  p "mcp_const_prefix" R.saved_prefix;
  pi "mcp_const_ttl" R.saved_ttl_ms;
  (* ---- next_retry: exponent, cap, 63-bit wrap ---- *)
  let nr_cases =
    [
      (None, 0); (None, 1000); (Some (retry 0 0), 5000);
      (Some (retry 1 0), 5000); (Some (retry 2 0), 5000);
      (Some (retry 3 0), 5000); (Some (retry 4 0), 5000);
      (Some (retry 5 0), 5000); (Some (retry 10 0), 5000);
      (Some (retry 13 0), 5000); (Some (retry 14 0), 5000);
      (Some (retry 60 0), 5000); (Some (retry 61 0), 5000);
      (Some (retry 62 0), 5000); (Some (retry 63 0), 5000);
      (Some (retry 64 0), 5000); (Some (retry 100 0), 5000);
      (Some (retry 127 0), 5000); (Some (retry 128 0), 5000);
      (Some (retry (-1) 0), 5000); (Some (retry (-2) 0), 5000);
      (Some (retry (-3) 0), 5000); (Some (retry (-63) 0), 5000);
      (Some (retry (-64) 0), 5000); (Some (retry (-65) 0), 5000);
      (Some (retry max_int 0), 5000);
      (Some (retry (max_int - 1) 0), 5000);
      (Some (retry min_int 0), 5000);
      (None, max_int); (None, min_int);
      (Some (retry 3 0), max_int);
      (Some (retry 61 0), max_int);
      (Some (retry 0 999), -5000);
    ]
  in
  List.iteri
    (fun i (prev, now) ->
      show_retry
        ("mcp_nr" ^ string_of_int i)
        (Some (R.next_retry prev now)))
    nr_cases;
  (* ---- next_cold_start_retry: 6 bound, pow4 ---- *)
  let cold_cases =
    [
      (None, 0); (None, 7000); (Some (retry 0 0), 7000);
      (Some (retry 1 0), 7000); (Some (retry 2 0), 7000);
      (Some (retry 3 0), 7000); (Some (retry 4 0), 7000);
      (Some (retry 5 0), 7000); (Some (retry 6 0), 7000);
      (Some (retry 7 0), 7000); (Some (retry 100 0), 7000);
      (* prev failures = max_int wraps to min_int, not > 6,
         so pow4(max_int) recurses to stack overflow in the
         oracle; likewise any prev failures < 0. Not in the
         table; the port keeps the recursive pow4. *)
      (None, max_int); (Some (retry 5 0), max_int);
      (None, min_int); (Some (retry 2 0), -100000);
    ]
  in
  List.iteri
    (fun i (prev, now) ->
      show_retry
        ("mcp_cold" ^ string_of_int i)
        (R.next_cold_start_retry prev now))
    cold_cases;
  (* ---- canonical_json ---- *)
  let canon_cases =
    [
      Json.Null; jb true; jb false; jn "0"; jn "-0"; jn "1e2";
      jn "007"; jn "1.50"; js ""; js "a\"b\\c\nd";
      js "\xff\x01\x7f"; jarr []; jobj [];
      jarr [ jn "3"; jn "1"; js "x" ];
      jobj [ ("b", jn "1"); ("a", jn "2") ];
      jobj [ ("b", jn "1"); ("a", jn "2"); ("b", jn "3");
             ("a", jn "4"); ("b", jn "5") ];
      jobj [ ("z", jobj [ ("y", jn "1"); ("x", jarr [ jobj
             [ ("b", jb true); ("a", Json.Null) ] ]) ]);
             ("a", js "s") ];
      jobj [ ("\xff", jn "1"); ("a", jn "2"); ("", jn "3");
             ("A", jn "4"); ("a\x00", jn "5") ];
      jarr [ jobj [ ("k2", jn "2"); ("k1", jn "1") ];
             jobj [ ("k1", jn "9") ] ];
      jobj [ ("a\"b", jn "1"); ("a\\b", jn "2"); ("a\nb", jn "3") ];
      jobj [ ("10", jn "1"); ("2", jn "2"); ("1", jn "3") ];
    ]
  in
  List.iteri
    (fun i v -> p ("mcp_canon" ^ string_of_int i) (R.canonical_json v))
    canon_cases;
  (* ---- saved_key ---- *)
  let remote ?(headers = None) ?(codemode = None) ?(identity = None)
      ?(disabled = None) ?(oauth = Mcp.Oauth_default) url : Mcp.server_config =
    Mcp.Remote
      { Mcp.url; headers; oauth; identity; disabled; codemode;
        timeout = None; protocol = None; pool = None }
  in
  let local ?(environment = None) ?(codemode = None) ?(cwd = None)
      ?(disabled = None) command : Mcp.server_config =
    Mcp.Local
      { Mcp.command; cwd; environment; disabled; codemode;
        timeout = None; protocol = None; pool = None }
  in
  let sk label ?workspace_id ?credential ?cwd config =
    p label (R.saved_key ?workspace_id ?credential ?cwd config)
  in
  sk "mcp_sk_r0" (remote "https://example.com/mcp");
  sk "mcp_sk_r_ws" ~workspace_id:"ws1" (remote "https://example.com/mcp");
  sk "mcp_sk_r_ws_empty" ~workspace_id:"" (remote "https://example.com/mcp");
  sk "mcp_sk_r_cred" ~credential:"cred1" (remote "https://example.com/mcp");
  sk "mcp_sk_r_cred_empty" ~credential:"" (remote "https://example.com/mcp");
  sk "mcp_sk_r_cwd_ignored" ~cwd:"/tmp/x" (remote "https://example.com/mcp");
  sk "mcp_sk_r_code_true" (remote ~codemode:(Some true) "https://e/mcp");
  sk "mcp_sk_r_code_false" (remote ~codemode:(Some false) "https://e/mcp");
  sk "mcp_sk_r_code_none" (remote ~codemode:None "https://e/mcp");
  sk "mcp_sk_r_hdr_empty" (remote ~headers:(Some []) "https://e/mcp");
  sk "mcp_sk_r_hdr_one"
    (remote ~headers:(Some [ ("Authorization", "Bearer x") ]) "https://e/mcp");
  sk "mcp_sk_r_hdr_order"
    (remote ~headers:(Some [ ("b", "2"); ("a", "1") ]) "https://e/mcp");
  sk "mcp_sk_r_hdr_order_rev"
    (remote ~headers:(Some [ ("a", "1"); ("b", "2") ]) "https://e/mcp");
  sk "mcp_sk_r_hdr_dup"
    (remote ~headers:(Some [ ("a", "1"); ("a", "2") ]) "https://e/mcp");
  sk "mcp_sk_r_hdr_dup_rev"
    (remote ~headers:(Some [ ("a", "2"); ("a", "1") ]) "https://e/mcp");
  sk "mcp_sk_r_identity" (remote ~identity:(Some "id1") "https://e/mcp");
  sk "mcp_sk_r_disabled" (remote ~disabled:(Some true) "https://e/mcp");
  sk "mcp_sk_r_oauth_off"
    (remote ~oauth:Mcp.Oauth_disabled "https://e/mcp");
  sk "mcp_sk_r_url_empty" (remote "");
  sk "mcp_sk_r_all" ~workspace_id:"w" ~credential:"c"
    (remote ~headers:(Some [ ("x", "y") ]) ~codemode:(Some false)
       "https://e/mcp?q=1");
  sk "mcp_sk_l0" (local [ "npx"; "-y"; "server" ]);
  sk "mcp_sk_l_empty_cmd" (local []);
  sk "mcp_sk_l_one" (local [ "run" ]);
  sk "mcp_sk_l_ws" ~workspace_id:"ws1" (local [ "run" ]);
  sk "mcp_sk_l_cwd" ~cwd:"/home/u/proj" (local [ "run" ]);
  sk "mcp_sk_l_cwd_empty" ~cwd:"" (local [ "run" ]);
  sk "mcp_sk_l_cfg_cwd_ignored" (local ~cwd:(Some "/cfg") [ "run" ]);
  sk "mcp_sk_l_cred_ignored" ~credential:"cred1" (local [ "run" ]);
  sk "mcp_sk_l_env_empty" (local ~environment:(Some []) [ "run" ]);
  sk "mcp_sk_l_env"
    (local ~environment:(Some [ ("B", "2"); ("A", "1") ]) [ "run" ]);
  sk "mcp_sk_l_env_rev"
    (local ~environment:(Some [ ("A", "1"); ("B", "2") ]) [ "run" ]);
  sk "mcp_sk_l_env_dup"
    (local ~environment:(Some [ ("A", "1"); ("A", "2") ]) [ "run" ]);
  sk "mcp_sk_l_code_true" (local ~codemode:(Some true) [ "run" ]);
  sk "mcp_sk_l_code_false" (local ~codemode:(Some false) [ "run" ]);
  sk "mcp_sk_l_disabled" (local ~disabled:(Some true) [ "run" ]);
  sk "mcp_sk_l_all" ~workspace_id:"w" ~cwd:"/p"
    (local ~environment:(Some [ ("K", "V") ]) [ "a"; "b c"; "" ]);
  (* ---- tool_to_json / encode_saved ---- *)
  let tool ?(title = None) ?(description = None) ?(output_schema = None)
      ?(annotations = None) ?(meta = None) ?(codemode = true)
      ?(server = "srv") name input_schema : Mcp.tool =
    { Mcp.server; name; title; description; input_schema;
      output_schema; annotations; meta; codemode }
  in
  let schema_obj = jobj [ ("type", js "object") ] in
  let t_full =
    tool ~title:(Some "T") ~description:(Some "D")
      ~output_schema:(Some (jobj [ ("type", js "string") ]))
      ~annotations:(Some (jobj [ ("readOnly", jb true) ]))
      ~meta:(Some (jobj [ ("k", jn "1") ]))
      "echo" schema_obj
  in
  pj "mcp_tj_full" (R.tool_to_json t_full);
  pj "mcp_tj_min" (R.tool_to_json (tool "echo" schema_obj));
  pj "mcp_tj_title_only"
    (R.tool_to_json (tool ~title:(Some "") "e" schema_obj));
  pj "mcp_tj_null_opts"
    (R.tool_to_json
       (tool ~output_schema:(Some Json.Null)
          ~annotations:(Some (jn "5")) ~meta:(Some (js "m"))
          "e" (jn "7")));
  pj "mcp_tj_codemode_false"
    (R.tool_to_json (tool ~codemode:false ~server:"other" "e" schema_obj));
  let skill_dyn : Mcp.skill =
    { Mcp.uri = "skill://a"; frontmatter = jobj [ ("name", js "a") ];
      resources = `Dynamic; raw = jobj [ ("uri", js "skill://a") ] }
  in
  let retained0 : R.retained =
    { R.tools = []; instructions = None; skills = [] }
  in
  pj "mcp_enc0" (R.encode_saved ~updated:0 retained0);
  pj "mcp_enc_neg" (R.encode_saved ~updated:(-5) retained0);
  pj "mcp_enc_max" (R.encode_saved ~updated:max_int retained0);
  pj "mcp_enc_full"
    (R.encode_saved ~updated:1700000000000
       { R.tools = [ t_full; tool "b" schema_obj ];
         instructions = Some "do things"; skills = [ skill_dyn ] });
  pj "mcp_enc_instr_empty"
    (R.encode_saved ~updated:1
       { retained0 with R.instructions = Some "" });
  (* ---- tool_of_json ---- *)
  let show_tool label = function
    | None -> Printf.printf "%s None\n" label
    | Some t ->
        p (label ^ ".server") t.Mcp.server;
        pb (label ^ ".codemode") t.Mcp.codemode;
        pj label (R.tool_to_json t)
  in
  let tof label v = show_tool label (R.tool_of_json ~server:"srv9" v) in
  tof "mcp_tof_min"
    (jobj [ ("name", js "echo"); ("inputSchema", schema_obj) ]);
  tof "mcp_tof_full"
    (jobj [ ("name", js "echo"); ("title", js "T");
            ("description", js "D"); ("inputSchema", schema_obj);
            ("outputSchema", jobj [ ("type", js "string") ]);
            ("annotations", jobj [ ("a", jb false) ]);
            ("_meta", jobj [ ("m", jn "2") ]);
            ("extra", jn "9"); ("codemode", jb false) ]);
  tof "mcp_tof_nonobj" (js "x");
  tof "mcp_tof_arr" (jarr []);
  tof "mcp_tof_no_name" (jobj [ ("inputSchema", schema_obj) ]);
  tof "mcp_tof_name_num"
    (jobj [ ("name", jn "3"); ("inputSchema", schema_obj) ]);
  tof "mcp_tof_no_schema" (jobj [ ("name", js "e") ]);
  tof "mcp_tof_schema_str"
    (jobj [ ("name", js "e"); ("inputSchema", js "object") ]);
  tof "mcp_tof_schema_notype"
    (jobj [ ("name", js "e"); ("inputSchema", jobj []) ]);
  tof "mcp_tof_schema_type_cap"
    (jobj [ ("name", js "e");
            ("inputSchema", jobj [ ("type", js "Object") ]) ]);
  tof "mcp_tof_schema_type_num"
    (jobj [ ("name", js "e");
            ("inputSchema", jobj [ ("type", jn "1") ]) ]);
  tof "mcp_tof_dup_name_first"
    (jobj [ ("name", js "first"); ("name", js "second");
            ("inputSchema", schema_obj) ]);
  tof "mcp_tof_dup_name_bad_first"
    (jobj [ ("name", jn "1"); ("name", js "second");
            ("inputSchema", schema_obj) ]);
  tof "mcp_tof_dup_type_first"
    (jobj [ ("name", js "e");
            ("inputSchema",
             jobj [ ("type", js "object"); ("type", js "string") ]) ]);
  tof "mcp_tof_dup_type_bad_first"
    (jobj [ ("name", js "e");
            ("inputSchema",
             jobj [ ("type", js "string"); ("type", js "object") ]) ]);
  tof "mcp_tof_dup_schema_first"
    (jobj [ ("name", js "e"); ("inputSchema", schema_obj);
            ("inputSchema", jobj [ ("type", js "string") ]) ]);
  tof "mcp_tof_bad_opts"
    (jobj [ ("name", js "e"); ("title", jn "1");
            ("description", Json.Null); ("inputSchema", schema_obj);
            ("outputSchema", js "x"); ("annotations", jarr []);
            ("_meta", jn "4") ]);
  tof "mcp_tof_null_opts"
    (jobj [ ("name", js "e"); ("inputSchema", schema_obj);
            ("outputSchema", Json.Null); ("annotations", Json.Null);
            ("_meta", Json.Null) ]);
  tof "mcp_tof_schema_extra"
    (jobj [ ("name", js "e");
            ("inputSchema",
             jobj [ ("type", js "object");
                    ("properties", jobj [ ("x", jobj []) ]) ]) ]);
  (* ---- decode_skill (Mcp subset) ---- *)
  let show_skill label = function
    | None -> Printf.printf "%s None\n" label
    | Some s ->
        p (label ^ ".uri") s.Mcp.uri;
        pj (label ^ ".frontmatter") s.Mcp.frontmatter;
        (match s.Mcp.resources with
         | `Dynamic -> Printf.printf "%s.resources Dynamic\n" label
         | `Files files ->
             pi (label ^ ".files.n") (List.length files);
             List.iteri
               (fun i (f : Mcp.skill_file_entry) ->
                 p (label ^ ".f" ^ string_of_int i ^ ".uri") f.Mcp.uri;
                 p (label ^ ".f" ^ string_of_int i ^ ".digest") f.Mcp.digest;
                 pi (label ^ ".f" ^ string_of_int i ^ ".size") f.Mcp.size)
               files);
        pj (label ^ ".raw") s.Mcp.raw
  in
  let fm = jobj [ ("name", js "sk"); ("description", js "d") ] in
  let skill_json ?(uri = js "skill://a") ?(frontmatter = fm)
      ?(resources = js "dynamic") () =
    jobj [ ("uri", uri); ("frontmatter", frontmatter);
           ("resources", resources) ]
  in
  show_skill "mcp_skill_dyn" (Mcp.decode_skill (skill_json ()));
  show_skill "mcp_skill_files"
    (Mcp.decode_skill
       (skill_json
          ~resources:
            (jarr [ jobj [ ("uri", js "a.md"); ("digest", js "sha256:x");
                           ("size", jn "42") ];
                    jobj [ ("uri", js "b.md"); ("digest", js "y");
                           ("size", jn "-5"); ("extra", jb true) ] ])
          ()));
  show_skill "mcp_skill_files_empty"
    (Mcp.decode_skill (skill_json ~resources:(jarr []) ()));
  show_skill "mcp_skill_size_float"
    (Mcp.decode_skill
       (skill_json
          ~resources:
            (jarr [ jobj [ ("uri", js "a"); ("digest", js "d");
                           ("size", jn "3.0") ] ])
          ()));
  show_skill "mcp_skill_size_frac"
    (Mcp.decode_skill
       (skill_json
          ~resources:
            (jarr [ jobj [ ("uri", js "a"); ("digest", js "d");
                           ("size", jn "3.9") ] ])
          ()));
  show_skill "mcp_skill_size_exp"
    (Mcp.decode_skill
       (skill_json
          ~resources:
            (jarr [ jobj [ ("uri", js "a"); ("digest", js "d");
                           ("size", jn "1e2") ] ])
          ()));
  show_skill "mcp_skill_size_huge"
    (Mcp.decode_skill
       (skill_json
          ~resources:
            (jarr [ jobj [ ("uri", js "a"); ("digest", js "d");
                           ("size", jn "9007199254740992") ] ])
          ()));
  show_skill "mcp_skill_size_str"
    (Mcp.decode_skill
       (skill_json
          ~resources:
            (jarr [ jobj [ ("uri", js "a"); ("digest", js "d");
                           ("size", js "42") ] ])
          ()));
  show_skill "mcp_skill_file_bad_one"
    (Mcp.decode_skill
       (skill_json
          ~resources:
            (jarr [ jobj [ ("uri", js "a"); ("digest", js "d");
                           ("size", jn "1") ];
                    jobj [ ("uri", js "b"); ("size", jn "2") ] ])
          ()));
  show_skill "mcp_skill_file_nonobj"
    (Mcp.decode_skill (skill_json ~resources:(jarr [ js "a" ]) ()));
  show_skill "mcp_skill_res_missing"
    (Mcp.decode_skill
       (jobj [ ("uri", js "u"); ("frontmatter", fm) ]));
  show_skill "mcp_skill_res_other"
    (Mcp.decode_skill (skill_json ~resources:(js "static") ()));
  show_skill "mcp_skill_res_obj"
    (Mcp.decode_skill (skill_json ~resources:(jobj []) ()));
  show_skill "mcp_skill_no_uri"
    (Mcp.decode_skill
       (jobj [ ("frontmatter", fm); ("resources", js "dynamic") ]));
  show_skill "mcp_skill_uri_num"
    (Mcp.decode_skill (skill_json ~uri:(jn "1") ()));
  show_skill "mcp_skill_fm_no_name"
    (Mcp.decode_skill
       (skill_json ~frontmatter:(jobj [ ("description", js "d") ]) ()));
  show_skill "mcp_skill_fm_no_desc"
    (Mcp.decode_skill
       (skill_json ~frontmatter:(jobj [ ("name", js "n") ]) ()));
  show_skill "mcp_skill_fm_name_num"
    (Mcp.decode_skill
       (skill_json
          ~frontmatter:(jobj [ ("name", jn "1"); ("description", js "d") ])
          ()));
  show_skill "mcp_skill_fm_empty_strs"
    (Mcp.decode_skill
       (skill_json
          ~frontmatter:(jobj [ ("name", js ""); ("description", js "") ])
          ()));
  show_skill "mcp_skill_fm_nonobj"
    (Mcp.decode_skill (skill_json ~frontmatter:(js "x") ()));
  show_skill "mcp_skill_nonobj" (Mcp.decode_skill (jarr []));
  show_skill "mcp_skill_dup_uri"
    (Mcp.decode_skill
       (jobj [ ("uri", js "first"); ("uri", js "second");
               ("frontmatter", fm); ("resources", js "dynamic") ]));
  (* ---- decode_saved ---- *)
  let show_retained label = function
    | None -> Printf.printf "%s None\n" label
    | Some r ->
        pi (label ^ ".tools.n") (List.length r.R.tools);
        List.iteri
          (fun i t ->
            show_tool (label ^ ".t" ^ string_of_int i) (Some t))
          r.R.tools;
        po (label ^ ".instructions") r.R.instructions;
        pi (label ^ ".skills.n") (List.length r.R.skills);
        List.iteri
          (fun i s ->
            show_skill (label ^ ".s" ^ string_of_int i) (Some s))
          r.R.skills
  in
  let ds label v = show_retained label (R.decode_saved ~server:"srv9" v) in
  let good_tool =
    jobj [ ("name", js "echo"); ("inputSchema", schema_obj) ]
  in
  ds "mcp_ds_none" None;
  ds "mcp_ds_nonobj" (Some (jarr []));
  ds "mcp_ds_empty_obj" (Some (jobj []));
  ds "mcp_ds_ok_empty"
    (Some (jobj [ ("updated", jn "123"); ("tools", jarr []) ]));
  ds "mcp_ds_updated_str"
    (Some (jobj [ ("updated", js "123"); ("tools", jarr []) ]));
  ds "mcp_ds_updated_null"
    (Some (jobj [ ("updated", Json.Null); ("tools", jarr []) ]));
  ds "mcp_ds_updated_bool"
    (Some (jobj [ ("updated", jb true); ("tools", jarr []) ]));
  ds "mcp_ds_updated_garbage_num"
    (Some (jobj [ ("updated", jn "abc"); ("tools", jarr []) ]));
  ds "mcp_ds_updated_neg"
    (Some (jobj [ ("updated", jn "-9"); ("tools", jarr []) ]));
  ds "mcp_ds_no_tools" (Some (jobj [ ("updated", jn "1") ]));
  ds "mcp_ds_tools_nonarr"
    (Some (jobj [ ("updated", jn "1"); ("tools", jobj []) ]));
  ds "mcp_ds_one_tool"
    (Some (jobj [ ("updated", jn "1"); ("tools", jarr [ good_tool ]) ]));
  ds "mcp_ds_bad_tool_whole"
    (Some (jobj [ ("updated", jn "1");
                  ("tools", jarr [ good_tool; jobj [ ("name", js "x") ] ]) ]));
  ds "mcp_ds_bad_tool_first"
    (Some (jobj [ ("updated", jn "1");
                  ("tools", jarr [ js "x"; good_tool ]) ]));
  ds "mcp_ds_instructions"
    (Some (jobj [ ("updated", jn "1"); ("tools", jarr []);
                  ("instructions", js "hi") ]));
  ds "mcp_ds_instructions_nonstring"
    (Some (jobj [ ("updated", jn "1"); ("tools", jarr []);
                  ("instructions", jn "5") ]));
  ds "mcp_ds_skills_mixed"
    (Some (jobj [ ("updated", jn "1"); ("tools", jarr []);
                  ("skills", jarr [ skill_json (); js "bad";
                                    skill_json ~uri:(js "skill://b") () ]) ]));
  ds "mcp_ds_skills_nonarr"
    (Some (jobj [ ("updated", jn "1"); ("tools", jarr []);
                  ("skills", jobj []) ]));
  ds "mcp_ds_skills_missing"
    (Some (jobj [ ("updated", jn "1"); ("tools", jarr [ good_tool ]) ]));
  ds "mcp_ds_dup_updated_bad_first"
    (Some (jobj [ ("updated", js "x"); ("updated", jn "1");
                  ("tools", jarr []) ]));
  ds "mcp_ds_dup_updated_good_first"
    (Some (jobj [ ("updated", jn "1"); ("updated", js "x");
                  ("tools", jarr []) ]));
  ds "mcp_ds_dup_tools_first"
    (Some (jobj [ ("updated", jn "1"); ("tools", jarr [ good_tool ]);
                  ("tools", jarr []) ]));
  ds "mcp_ds_roundtrip"
    (Some
       (R.encode_saved ~updated:999
          { R.tools = [ t_full ]; instructions = Some "ins";
            skills = [ skill_dyn ] }));
  (* ---- prune SQL ---- *)
  po "mcp_prefix_end" (Kv.prefix_end R.saved_prefix);
  p "mcp_sql_text_prefix" (Sqlite_store.sql_text R.saved_prefix);
  p "mcp_sql_text_quote" (Sqlite_store.sql_text "a'b\xff");
  let prune_case label now =
    Sqlite_store.probe_now := now;
    Sqlite_store.exec_count := 0;
    R.prune ();
    pi (label ^ ".count") !Sqlite_store.exec_count;
    p label !Sqlite_store.last_exec
  in
  prune_case "mcp_prune0" 0L;
  prune_case "mcp_prune_now" 1700000000000L;
  prune_case "mcp_prune_neg" (-1000L);
  prune_case "mcp_prune_ttl_edge" 2592000000L;
  prune_case "mcp_prune_max" Int64.max_int;
  prune_case "mcp_prune_min" Int64.min_int
