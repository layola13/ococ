(* Probe: pin managed_policy + Permission managed/wildcard
   subset oracle semantics before the Rattle port (slice 19).
   json.ml is a verbatim copy of cat-sla lib and
   managed_policy.ml is verbatim except the pattern variable
   [effect] renamed [effect_] (OCaml 5.3 reserves [effect];
   see its header); permission.ml is the verbatim extract
   lib/permission.ml:170-393 + 753-787; config_load.ml the
   entry type extract lib/config_load.ml:18-31; config.ml
   the Config.t policies-field subset (lib/config.ml:80);
   credential.ml the types + active_entry extract
   (lib/credential.ml:9-28, 202-217, 249-266). The scenario
   body man_run is reused as oracle_man.inc for the
   differential. *)

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)
let po label = function
  | None -> Printf.printf "%s None\n" label
  | Some s -> p label s
let pj label j = p label (Json.to_string j)

(* managed_policy + permission managed subset: scenario
   fragment, assumes hex/p/po/pj. Output lines prefixed
   man_, mirroring rattle_man.inc. Oracle substitutes in
   this directory: permission.ml (verbatim extract
   lib/permission.ml:170-393 + 753-787), config_load.ml
   (entry type, lib/config_load.ml:18-31), config.ml
   (Config.t policies field, lib/config.ml:80),
   credential.ml (types + active_entry extract);
   json.ml is a verbatim oracle copy; managed_policy.ml is
   verbatim except the pattern variable [effect] renamed
   [effect_] (OCaml 5.3 reserves [effect]; see its header).
   Same table as probe_man.ml man_run. *)
let man_run () =
  let module MP = Managed_policy in
  let module PM = Permission in
  let pi label n = Printf.printf "%s %d\n" label n in
  let pb label b = Printf.printf "%s %b\n" label b in
  let js s = Json.String s in
  let jn s = Json.Number s in
  let jb b = Json.Bool b in
  let jobj fields = Json.Object fields in
  let jarr items = Json.Array items in
  let stmt a r e m : PM.managed_statement =
    { PM.m_action = a; m_resource = r; m_effect = e; m_message = m }
  in
  let show_stmts label stmts =
    pi (label ^ ".n") (List.length stmts);
    List.iteri
      (fun i (s : PM.managed_statement) ->
        p
          (label ^ "." ^ string_of_int i)
          (s.PM.m_action ^ "|" ^ s.m_resource ^ "|" ^ s.m_effect ^ "|"
         ^ s.m_message))
      stmts
  in
  let pol a r e =
    jobj [ ("action", js a); ("resource", js r); ("effect", js e) ]
  in
  let polm a r e m =
    jobj
      [ ("action", js a); ("resource", js r); ("effect", js e);
        ("message", js m) ]
  in
  (* --- platform pin (this machine: Linux) --- *)
  p "man_os_type" Sys.os_type;
  pb "man_platform_ignores_case" (Lazy.force PM.platform_ignores_case);
  pb "man_file_exists_core"
    (Sys.file_exists "/System/Library/CoreServices");
  (* --- policy_blocked_message --- *)
  p "man_pbm_none" (PM.policy_blocked_message None);
  p "man_pbm_empty" (PM.policy_blocked_message (Some ""));
  p "man_pbm_org" (PM.policy_blocked_message (Some "Acme"));
  p "man_pbm_org_space" (PM.policy_blocked_message (Some "A B Corp"));
  p "man_pbm_org_utf8" (PM.policy_blocked_message (Some "\xc3\xa9"));
  (* --- statements_of_json: basics + message defaulting --- *)
  show_stmts "man_sj_empty" (MP.statements_of_json []);
  show_stmts "man_sj_basic"
    (MP.statements_of_json
       [ pol "provider.use" "gpt" "deny";
         polm "provider.use" "claude" "allow" "custom msg";
         pol "tool.use" "*" "deny" ]);
  show_stmts "man_sj_message_param"
    (MP.statements_of_json ~message:"Custom default"
       [ pol "a" "r1" "deny";
         polm "a" "r2" "deny" "own";
         jobj
           [ ("action", js "a"); ("resource", js "r3");
             ("effect", js "deny"); ("message", jn "7") ];
         polm "a" "r4" "deny" "" ]);
  show_stmts "man_sj_message_none"
    (MP.statements_of_json ?message:None [ pol "a" "r" "allow" ]);
  show_stmts "man_sj_message_empty_param"
    (MP.statements_of_json ~message:"" [ pol "a" "r" "deny" ]);
  (* --- statements_of_json: filtering --- *)
  show_stmts "man_sj_filter_missing"
    (MP.statements_of_json
       [ jobj [ ("resource", js "r"); ("effect", js "deny") ];
         jobj [ ("action", js "a"); ("effect", js "deny") ];
         jobj [ ("action", js "a"); ("resource", js "r") ];
         jobj [] ]);
  show_stmts "man_sj_filter_types"
    (MP.statements_of_json
       [ jobj
           [ ("action", jn "1"); ("resource", js "r");
             ("effect", js "deny") ];
         jobj
           [ ("action", js "a"); ("resource", jb true);
             ("effect", js "deny") ];
         jobj
           [ ("action", js "a"); ("resource", js "r");
             ("effect", Json.Null) ];
         jobj
           [ ("action", js "a"); ("resource", jarr [ js "r" ]);
             ("effect", js "deny") ];
         jobj
           [ ("action", jobj []); ("resource", js "r");
             ("effect", js "allow") ] ]);
  show_stmts "man_sj_filter_effect"
    (MP.statements_of_json
       [ pol "a" "r1" "ask"; pol "a" "r2" "Allow"; pol "a" "r3" "DENY";
         pol "a" "r4" "allow "; pol "a" "r5" " deny"; pol "a" "r6" "";
         pol "a" "r7" "allow"; pol "a" "r8" "deny" ]);
  show_stmts "man_sj_filter_nonobject"
    (MP.statements_of_json
       [ js "x"; jn "3"; jb false; Json.Null; jarr [ pol "a" "r" "deny" ];
         pol "a" "r" "deny" ]);
  show_stmts "man_sj_empty_strings"
    (MP.statements_of_json [ pol "" "" "deny"; pol "" "r" "allow" ]);
  show_stmts "man_sj_extra_fields"
    (MP.statements_of_json
       [ jobj
           [ ("action", js "a"); ("resource", js "r");
             ("effect", js "deny"); ("extra", jn "1");
             ("message", js "m"); ("zzz", Json.Null) ] ]);
  (* duplicate keys: Json.find first match wins *)
  show_stmts "man_sj_dup_keys"
    (MP.statements_of_json
       [ jobj
           [ ("action", js "first"); ("action", js "second");
             ("resource", js "r1"); ("resource", js "r2");
             ("effect", js "deny"); ("effect", js "allow");
             ("message", js "m1"); ("message", js "m2") ];
         jobj
           [ ("action", jn "1"); ("action", js "a");
             ("resource", js "r"); ("effect", js "deny") ];
         jobj
           [ ("action", js "a"); ("resource", js "r");
             ("effect", js "ask"); ("effect", js "deny") ] ]);
  (* --- statements_of_entries --- *)
  let info policies : Config.t =
    { Config.empty with Config.policies = policies }
  in
  let doc policies =
    Config_load.Document { path = Some "/cfg.json"; info = info policies }
  in
  let wellknown policies =
    Config_load.Wellknown
      { integration_id = "https://example.com"; info = info policies }
  in
  let integ organization policies =
    Config_load.Integration
      { integration_id = "console"; organization; info = info policies }
  in
  let dir = Config_load.Directory "/some/dir" in
  show_stmts "man_se_empty" (MP.statements_of_entries []);
  show_stmts "man_se_directory" (MP.statements_of_entries [ dir ]);
  show_stmts "man_se_document_rev"
    (MP.statements_of_entries
       [ doc
           (Some
              [ pol "a" "r1" "deny"; pol "a" "r2" "allow";
                pol "a" "r3" "deny" ]) ]);
  show_stmts "man_se_document_none" (MP.statements_of_entries [ doc None ]);
  show_stmts "man_se_document_some_empty"
    (MP.statements_of_entries [ doc (Some []) ]);
  show_stmts "man_se_wellknown_rev"
    (MP.statements_of_entries
       [ wellknown (Some [ pol "a" "r1" "deny"; pol "a" "r2" "allow" ]) ]);
  show_stmts "man_se_wellknown_none"
    (MP.statements_of_entries [ wellknown None ]);
  show_stmts "man_se_integration_org"
    (MP.statements_of_entries
       [ integ (Some "Acme")
           (Some [ pol "a" "r1" "deny"; pol "a" "r2" "allow" ]) ]);
  show_stmts "man_se_integration_org_none"
    (MP.statements_of_entries
       [ integ None (Some [ pol "a" "r1" "deny" ]) ]);
  show_stmts "man_se_integration_org_empty"
    (MP.statements_of_entries
       [ integ (Some "") (Some [ pol "a" "r1" "deny" ]) ]);
  show_stmts "man_se_integration_own_message"
    (MP.statements_of_entries
       [ integ (Some "Acme") (Some [ polm "a" "r1" "deny" "own msg" ]) ]);
  show_stmts "man_se_integration_none"
    (MP.statements_of_entries [ integ (Some "Acme") None ]);
  show_stmts "man_se_mixed_order"
    (MP.statements_of_entries
       [ integ (Some "Acme")
           (Some [ pol "a" "i1" "deny"; pol "a" "i2" "allow" ]);
         dir;
         doc (Some [ pol "a" "d1" "deny"; pol "a" "d2" "allow" ]);
         wellknown (Some [ pol "a" "w1" "deny" ]);
         doc (Some [ pol "a" "d3" "allow" ]) ]);
  (* earliest entry wins over later document allow *)
  let entries_decision =
    MP.statements_of_entries
      [ integ (Some "Acme") (Some [ pol "provider.use" "gpt" "deny" ]);
        doc (Some [ pol "provider.use" "gpt" "allow" ]) ]
  in
  p "man_se_earliest_decision"
    (MP.decision entries_decision "provider.use" "gpt");
  (* within one document the last statement wins (rev) *)
  let doc_last =
    MP.statements_of_entries
      [ doc
          (Some
             [ pol "provider.use" "gpt" "allow";
               pol "provider.use" "gpt" "deny" ]) ]
  in
  p "man_se_document_last_wins" (MP.decision doc_last "provider.use" "gpt");
  (* --- decision / denied / managed_decision --- *)
  let dec label stmts action resource =
    p label (MP.decision stmts action resource)
  in
  dec "man_dec_empty" [] "provider.use" "gpt";
  dec "man_dec_deny" [ stmt "provider.use" "gpt" "deny" "m" ]
    "provider.use" "gpt";
  dec "man_dec_allow" [ stmt "provider.use" "gpt" "allow" "m" ]
    "provider.use" "gpt";
  dec "man_dec_no_match" [ stmt "provider.use" "gpt" "deny" "m" ]
    "provider.use" "claude";
  dec "man_dec_action_mismatch" [ stmt "mcp.use" "gpt" "deny" "m" ]
    "provider.use" "gpt";
  dec "man_dec_earliest_deny"
    [ stmt "a" "r" "deny" "m"; stmt "a" "r" "allow" "m" ] "a" "r";
  dec "man_dec_earliest_allow"
    [ stmt "a" "r" "allow" "m"; stmt "a" "r" "deny" "m" ] "a" "r";
  dec "man_dec_wildcard_star" [ stmt "a" "*" "deny" "m" ] "a" "anything";
  dec "man_dec_wildcard_prefix" [ stmt "a" "gpt-*" "deny" "m" ] "a"
    "gpt-5";
  dec "man_dec_wildcard_quest" [ stmt "a" "gp?" "deny" "m" ] "a" "gpt";
  dec "man_dec_effect_verbatim" [ stmt "a" "r" "ask" "m" ] "a" "r";
  dec "man_dec_backslash_resource" [ stmt "a" "x\\y" "deny" "m" ] "a" "x/y";
  (* path actions: ignores_case on Linux is platform (false) *)
  dec "man_dec_read_case" [ stmt "read" "/Foo/Bar" "deny" "m" ] "read"
    "/foo/bar";
  dec "man_dec_read_exact" [ stmt "read" "/Foo/Bar" "deny" "m" ] "read"
    "/Foo/Bar";
  dec "man_dec_edit_case" [ stmt "edit" "/Foo" "deny" "m" ] "edit" "/foo";
  dec "man_dec_extdir_case"
    [ stmt "external_directory" "/Foo" "deny" "m" ] "external_directory"
    "/foo";
  dec "man_dec_provider_case" [ stmt "provider.use" "GPT" "deny" "m" ]
    "provider.use" "gpt";
  pb "man_denied_true"
    (MP.denied [ stmt "a" "r" "deny" "m" ] "a" "r");
  pb "man_denied_false_allow"
    (MP.denied [ stmt "a" "r" "allow" "m" ] "a" "r");
  pb "man_denied_false_none" (MP.denied [] "a" "r");
  pb "man_denied_false_ask" (MP.denied [ stmt "a" "r" "ask" "m" ] "a" "r");
  p "man_managed_decision_direct"
    (PM.managed_decision [ stmt "a" "r" "deny" "m" ] "a" "r");
  (* --- ignores_case direct --- *)
  let ic label ?options action resource =
    pb label (PM.ignores_case ?options action resource)
  in
  let ci_true : PM.evaluate_options =
    { PM.case_insensitive = Some true; machine_case_insensitive = None }
  in
  let ci_false : PM.evaluate_options =
    { PM.case_insensitive = Some false; machine_case_insensitive = None }
  in
  let machine_log = ref [] in
  let machine_opts answer : PM.evaluate_options =
    { PM.case_insensitive = None;
      machine_case_insensitive =
        Some
          (fun prefix ->
            machine_log := prefix :: !machine_log;
            answer) }
  in
  ic "man_ic_nonpath_none" "provider.use" None;
  ic "man_ic_nonpath_windows" "provider.use" (Some "C:\\Users\\X");
  ic "man_ic_nonpath_ci_true" ~options:ci_true "tool.use" None;
  ic "man_ic_read_none_default" "read" None;
  ic "man_ic_read_none_ci_true" ~options:ci_true "read" None;
  ic "man_ic_read_none_ci_false" ~options:ci_false "read" None;
  ic "man_ic_read_posix_default" "read" (Some "/home/User");
  ic "man_ic_read_posix_ci_true" ~options:ci_true "read"
    (Some "/home/User");
  ic "man_ic_windows_backslash" "read" (Some "C:\\Users\\X");
  ic "man_ic_windows_backslash_ci_false" ~options:ci_false "read"
    (Some "C:\\Users\\X");
  ic "man_ic_windows_slash" "edit" (Some "C:/Users/X");
  ic "man_ic_windows_unc_slash" "read" (Some "//server/share");
  ic "man_ic_windows_unc_backslash" "read" (Some "\\\\server\\share");
  ic "man_ic_windows_drive_root" "read" (Some "c:\\");
  ic "man_ic_drive_no_slash_default" "read" (Some "C:foo");
  ic "man_ic_drive_no_slash_ci_true" ~options:ci_true "read" (Some "C:foo");
  ic "man_ic_machine_windows_rest" ~options:ci_false "read"
    (Some "myhost:C:\\Users");
  ic "man_ic_local_windows_rest" ~options:ci_false "read"
    (Some "local:C:\\Users");
  ic "man_ic_workspace_windows_rest" ~options:ci_false "read"
    (Some "wrk_abc123:C:\\Users");
  ic "man_ic_workspace_posix_ci_true" ~options:ci_true "read"
    (Some "wrk_abc123:/home/x");
  ic "man_ic_workspace_short_prefix" ~options:ci_true "read"
    (Some "wrk_:/home/x");
  ic "man_ic_workspace_bad_char" ~options:ci_true "read"
    (Some "wrk_a b:/home/x");
  ic "man_ic_local_posix_default" "read" (Some "local:/home/x");
  ic "man_ic_local_posix_ci_true" ~options:ci_true "read"
    (Some "local:/home/x");
  ic "man_ic_machine_posix_machine_true"
    ~options:(machine_opts (Some true)) "read" (Some "myhost:/home/x");
  ic "man_ic_machine_posix_machine_false"
    ~options:
      { PM.case_insensitive = Some true;
        machine_case_insensitive = Some (fun _ -> Some false) }
    "read" (Some "myhost:/home/x");
  ic "man_ic_machine_posix_machine_none_ci_true"
    ~options:
      { PM.case_insensitive = Some true;
        machine_case_insensitive = Some (fun _ -> None) }
    "read" (Some "myhost:/home/x");
  ic "man_ic_machine_posix_machine_none_default"
    ~options:(machine_opts None) "read" (Some "myhost:/home/x");
  ic "man_ic_machine_tilde_rest" ~options:(machine_opts (Some true))
    "read" (Some "myhost:~");
  ic "man_ic_machine_star_rest" ~options:(machine_opts (Some true)) "read"
    (Some "myhost:*");
  ic "man_ic_machine_backslash_rest" ~options:(machine_opts (Some true))
    "read" (Some "myhost:\\x");
  ic "man_ic_machine_unc_rest" ~options:ci_false "read"
    (Some "myhost://server/share");
  ic "man_ic_machine_relative_rest_default" "read" (Some "myhost:relative");
  ic "man_ic_machine_relative_rest_ci_true" ~options:ci_true "read"
    (Some "myhost:relative");
  ic "man_ic_machine_empty_rest" ~options:ci_true "read" (Some "myhost:");
  ic "man_ic_machine_name_capital" ~options:ci_true "read"
    (Some "MyHost:/home/x");
  ic "man_ic_machine_name_two_chars" ~options:(machine_opts (Some true))
    "read" (Some "ab:/home/x");
  ic "man_ic_machine_name_dash" ~options:(machine_opts (Some true)) "read"
    (Some "a-b:/home/x");
  ic "man_ic_machine_name_leading_dash" ~options:ci_true "read"
    (Some "-ab:/home/x");
  ic "man_ic_colon_first" ~options:ci_true "read" (Some ":foo");
  ic "man_ic_no_colon" ~options:ci_true "read" (Some "relative/path");
  ic "man_ic_external_directory_windows" "external_directory"
    (Some "D:\\Data");
  pi "man_ic_machine_log_n" (List.length !machine_log);
  List.iteri
    (fun i prefix ->
      p ("man_ic_machine_log." ^ string_of_int i) prefix)
    (List.rev !machine_log);
  (* --- wildcard_match --- *)
  let wm label input pattern ignore_case =
    pb label (PM.wildcard_match ~ignore_case input pattern)
  in
  wm "man_wm_exact" "abc" "abc" false;
  wm "man_wm_mismatch" "abc" "abd" false;
  wm "man_wm_empty_empty" "" "" false;
  wm "man_wm_empty_star" "" "*" false;
  wm "man_wm_star_empty" "abc" "" false;
  wm "man_wm_quest_one" "a" "?" false;
  wm "man_wm_quest_empty" "" "?" false;
  wm "man_wm_quest_two" "ab" "?" false;
  wm "man_wm_quest_mid" "abc" "a?c" false;
  wm "man_wm_star_mid" "aXXbYY" "a*b*" false;
  wm "man_wm_star_backtrack" "aaab" "*a*a*a*b" false;
  wm "man_wm_star_backtrack_fail" "aaa" "*a*a*a*b" false;
  wm "man_wm_literal_dot" "abc" "a.c" false;
  wm "man_wm_literal_dot_match" "a.c" "a.c" false;
  wm "man_wm_literal_brackets" "a" "[a]" false;
  wm "man_wm_literal_plus" "a+b" "a+b" false;
  wm "man_wm_literal_plus_fail" "aab" "a+b" false;
  wm "man_wm_case_sensitive" "AbC" "aBc" false;
  wm "man_wm_case_insensitive" "AbC" "aBc" true;
  (* trailing " *" optional group *)
  wm "man_wm_trail_bare" "foo" "foo *" false;
  wm "man_wm_trail_args" "foo bar baz" "foo *" false;
  wm "man_wm_trail_space_only" "foo " "foo *" false;
  wm "man_wm_trail_no_space" "foobar" "foo *" false;
  wm "man_wm_trail_tab" "foo\tbar" "foo *" false;
  wm "man_wm_trail_star_only" "anything" "*" false;
  wm "man_wm_trail_space_star_empty" "" " *" false;
  wm "man_wm_trail_space_star_arg" " x" " *" false;
  wm "man_wm_trail_space_star_bare" "x" " *" false;
  wm "man_wm_trail_mid_star" "foo xbar" "foo *bar" false;
  wm "man_wm_trail_mid_star_empty" "foo bar" "foo *bar" false;
  wm "man_wm_trail_mid_star_bare" "foo" "foo *bar" false;
  wm "man_wm_trail_double" "a" "a * *" false;
  wm "man_wm_trail_double_space" "a " "a * *" false;
  wm "man_wm_trail_double_args" "a x y" "a * *" false;
  wm "man_wm_trail_quest_prefix" "ab" "a? *" false;
  wm "man_wm_trail_quest_prefix_args" "ab cd" "a? *" false;
  (* slash normalization, both sides; backslash is not escape *)
  wm "man_wm_slash_input" "a\\b\\c" "a/b/c" false;
  wm "man_wm_slash_pattern" "a/b" "a\\b" false;
  wm "man_wm_slash_star" "a/xb" "a\\*b" false;
  wm "man_wm_slash_star_literal" "a*b" "a\\*b" false;
  wm "man_wm_slash_quest" "a\\b" "a?b" false;
  (* case folding ranges (JS RegExp i flag subset) *)
  wm "man_wm_fold_latin1" "\xc3\xa0" "\xc3\x80" true;
  wm "man_wm_fold_latin1_off" "\xc3\xa0" "\xc3\x80" false;
  wm "man_wm_fold_times_self" "\xc3\x97" "\xc3\x97" true;
  wm "man_wm_fold_times_divide" "\xc3\xb7" "\xc3\x97" true;
  wm "man_wm_fold_greek" "\xce\xb1" "\xce\x91" true;
  wm "man_wm_fold_sigma" "\xcf\x83" "\xce\xa3" true;
  wm "man_wm_fold_final_sigma" "\xcf\x82" "\xce\xa3" true;
  wm "man_wm_fold_cyrillic" "\xd0\xb0" "\xd0\x90" true;
  wm "man_wm_fold_kelvin" "k" "\xe2\x84\xaa" true;
  wm "man_wm_fold_kelvin_cap" "K" "\xe2\x84\xaa" true;
  wm "man_wm_fold_y_diaeresis" "\xc3\xbf" "\xc5\xb8" true;
  wm "man_wm_fold_long_s" "s" "\xc5\xbf" true;
  wm "man_wm_fold_long_s_cap" "S" "\xc5\xbf" true;
  wm "man_wm_fold_dotted_i" "i" "\xc4\xb0" true;
  wm "man_wm_fold_sharp_s" "\xc3\x9f" "\xc3\x9f" true;
  wm "man_wm_fold_sharp_s_ss" "SS" "\xc3\x9f" true;
  (* UTF-16 code units *)
  wm "man_wm_astral_quest" "\xf0\x9f\x98\x80" "?" false;
  wm "man_wm_astral_quest2" "\xf0\x9f\x98\x80" "??" false;
  wm "man_wm_astral_star" "\xf0\x9f\x98\x80" "*" false;
  wm "man_wm_astral_exact" "\xf0\x9f\x98\x80" "\xf0\x9f\x98\x80" false;
  wm "man_wm_astral_suffix_quest" "\xf0\x9f\x98\x80x"
    "\xf0\x9f\x98\x80?" false;
  wm "man_wm_astral_suffix_quest_missing" "\xf0\x9f\x98\x80"
    "\xf0\x9f\x98\x80?" false;
  wm "man_wm_astral_star_prefix" "x\xf0\x9f\x98\x80" "*\xf0\x9f\x98\x80"
    false;
  wm "man_wm_bmp_quest" "\xc3\xa9" "?" false;
  wm "man_wm_combining_quest" "e\xcc\x81" "?" false;
  wm "man_wm_combining_quest2" "e\xcc\x81" "??" false;
  (* invalid UTF-8: each bad byte is its own unit *)
  wm "man_wm_invalid_ff_quest" "\xff" "?" false;
  wm "man_wm_invalid_ff_exact" "\xff" "\xff" false;
  wm "man_wm_invalid_ff_vs_fe" "\xfe" "\xff" false;
  wm "man_wm_overlong_quest" "\xc0\x80" "?" false;
  wm "man_wm_overlong_quest2" "\xc0\x80" "??" false;
  wm "man_wm_truncated_quest" "\xe2\x82" "?" false;
  wm "man_wm_truncated_quest2" "\xe2\x82" "??" false;
  wm "man_wm_cesu_quest" "\xed\xa0\x80" "?" false;
  wm "man_wm_cesu_exact" "\xed\xa0\x80" "\xed\xa0\x80" false;
  wm "man_wm_beyond_max_quest" "\xf4\x90\x80\x80" "?" false;
  wm "man_wm_beyond_max_quest2" "\xf4\x90\x80\x80" "??" false;
  wm "man_wm_lone_cont_quest" "\x80" "?" false;
  (* a bad byte pushes 0x110000+c, which push() then splits
     into a surrogate pair: two units per bad byte *)
  wm "man_wm_invalid_ff_quest2" "\xff" "??" false;
  wm "man_wm_overlong_quest4" "\xc0\x80" "????" false;
  wm "man_wm_truncated_quest4" "\xe2\x82" "????" false;
  (* --- plugin_denied --- *)
  let plug label stmts target spec =
    pb label (MP.plugin_denied stmts ~target ~spec)
  in
  let pdeny r = stmt "plugin.use" r "deny" "m" in
  let pallow r = stmt "plugin.use" r "allow" "m" in
  plug "man_plug_empty" [] "foo" "foo";
  plug "man_plug_deny_target" [ pdeny "foo" ] "foo" "foo@1";
  plug "man_plug_deny_spec" [ pdeny "foo@1" ] "foo" "foo@1";
  plug "man_plug_deny_neither" [ pdeny "bar" ] "foo" "foo@1";
  plug "man_plug_deny_wildcard_target" [ pdeny "foo*" ] "foobar" "spec";
  plug "man_plug_deny_wildcard_spec" [ pdeny "git+https://*" ]
    "/cache/plug" "git+https://example.com/plug";
  plug "man_plug_allow_exact" [ pallow "foo" ] "foo" "foo";
  plug "man_plug_allow_then_deny" [ pallow "foo"; pdeny "foo" ] "foo" "foo";
  plug "man_plug_deny_then_allow" [ pdeny "foo"; pallow "foo" ] "foo" "foo";
  plug "man_plug_other_action" [ stmt "provider.use" "foo" "deny" "m" ]
    "foo" "foo";
  plug "man_plug_other_then_allow"
    [ stmt "provider.use" "*" "deny" "m"; pallow "foo" ] "foo" "foo";
  (* allow wildcard never matches a scheme target unless bare * *)
  plug "man_plug_allow_wildcard_scheme"
    [ pallow "git+https://*"; pdeny "*" ] "git+https://example.com/plug"
    "git+https://example.com/plug";
  plug "man_plug_allow_bare_star_scheme" [ pallow "*"; pdeny "*" ]
    "git+https://example.com/plug" "git+https://example.com/plug";
  plug "man_plug_allow_double_star_scheme" [ pallow "**"; pdeny "*" ]
    "git+https://example.com/plug" "git+https://example.com/plug";
  plug "man_plug_allow_quest_scheme"
    [ pallow "git?https://example.com/plug"; pdeny "*" ]
    "git+https://example.com/plug" "git+https://example.com/plug";
  plug "man_plug_allow_exact_scheme"
    [ pallow "git+https://example.com/plug"; pdeny "*" ]
    "git+https://example.com/plug" "git+https://example.com/plug";
  plug "man_plug_allow_wildcard_absolute_colon"
    [ pallow "/abs:*"; pdeny "*" ] "/abs:path" "/abs:path";
  plug "man_plug_allow_wildcard_relative_no_colon"
    [ pallow "plugins/*"; pdeny "*" ] "plugins/foo" "plugins/foo";
  plug "man_plug_allow_wildcard_relative_colon"
    [ pallow "a:*"; pdeny "*" ] "a:b" "a:b";
  plug "man_plug_deny_wildcard_scheme" [ pdeny "git+https://*" ]
    "git+https://example.com/plug" "spec";
  (* allow is not consulted against the spec *)
  plug "man_plug_allow_spec_not_consulted"
    [ pallow "git+https://*"; pdeny "*" ] "/cache/plug"
    "git+https://example.com/plug";
  plug "man_plug_effect_ask_star"
    [ stmt "plugin.use" "*" "ask" "m"; pdeny "*" ]
    "git+https://example.com/plug" "spec";
  plug "man_plug_deny_star_empty" [ pdeny "*" ] "" "";
  plug "man_plug_deny_quest_empty" [ pdeny "?" ] "" "";
  plug "man_plug_allow_trail_space_star" [ pallow "foo *"; pdeny "*" ]
    "foo" "foo";
  (* --- account_of_value --- *)
  let keyv metadata : Credential.value =
    Credential.Key { key = "k"; metadata }
  in
  let oauthv metadata : Credential.value =
    Credential.OAuth
      { method_id = "m"; refresh = "r"; access = "a"; expires = 0;
        metadata }
  in
  let extv metadata : Credential.value =
    Credential.External { method_id = "m"; metadata }
  in
  let acct label value = po label (MP.account_of_value value) in
  acct "man_acct_key_none" (keyv None);
  acct "man_acct_key_empty" (keyv (Some []));
  acct "man_acct_org" (keyv (Some [ ("orgID", js "org1") ]));
  acct "man_acct_account" (keyv (Some [ ("accountID", js "acct1") ]));
  acct "man_acct_org_wins"
    (keyv (Some [ ("accountID", js "acct1"); ("orgID", js "org1") ]));
  acct "man_acct_org_empty_fallback"
    (keyv (Some [ ("orgID", js ""); ("accountID", js "acct1") ]));
  acct "man_acct_org_empty_only" (keyv (Some [ ("orgID", js "") ]));
  acct "man_acct_org_number_fallback"
    (keyv (Some [ ("orgID", jn "5"); ("accountID", js "acct1") ]));
  acct "man_acct_org_bool" (keyv (Some [ ("orgID", jb true) ]));
  acct "man_acct_account_empty" (keyv (Some [ ("accountID", js "") ]));
  acct "man_acct_dup_org_first_empty"
    (keyv
       (Some
          [ ("orgID", js ""); ("orgID", js "org2");
            ("accountID", js "acct1") ]));
  acct "man_acct_dup_org_first_wins"
    (keyv (Some [ ("orgID", js "org1"); ("orgID", js "org2") ]));
  acct "man_acct_dup_account_first_empty"
    (keyv (Some [ ("accountID", js ""); ("accountID", js "acct2") ]));
  acct "man_acct_case_sensitive" (keyv (Some [ ("OrgID", js "org1") ]));
  acct "man_acct_other_fields"
    (keyv (Some [ ("other", js "x"); ("orgID", js "org1") ]));
  acct "man_acct_oauth" (oauthv (Some [ ("orgID", js "org9") ]));
  acct "man_acct_oauth_none" (oauthv None);
  acct "man_acct_external" (extv (Some [ ("accountID", js "acct9") ]));
  acct "man_acct_external_none" (extv None);
  (* --- integration_resource --- *)
  p "man_ires_none" (MP.integration_resource "svc" None);
  p "man_ires_account" (MP.integration_resource "svc" (Some "org1"));
  p "man_ires_empty_account" (MP.integration_resource "svc" (Some ""));
  p "man_ires_empty_id" (MP.integration_resource "" (Some "org1"));
  (* --- integration_denied --- *)
  let entry id integration_id active value : Credential.entry =
    { Credential.id; integration_id; label = id; active; value }
  in
  let store_of rows =
    let store = Credential.create_store () in
    store.Credential.rows <-
      List.map (fun (seq, e) -> { Credential.entry = e; seq }) rows;
    store
  in
  let org_value org = keyv (Some [ ("orgID", js org) ]) in
  let idec label stmts store integration_id =
    pb label (MP.integration_denied stmts store integration_id)
  in
  let ideny r = stmt "integration.use" r "deny" "m" in
  let iallow r = stmt "integration.use" r "allow" "m" in
  idec "man_idec_no_cred_bare_deny" [ ideny "svc" ] (store_of []) "svc";
  idec "man_idec_no_cred_account_deny" [ ideny "svc#org1" ] (store_of [])
    "svc";
  let store_org1 =
    store_of [ (1, entry "c1" "svc" true (org_value "org1")) ]
  in
  idec "man_idec_org_match" [ ideny "svc#org1" ] store_org1 "svc";
  idec "man_idec_org_bare_no_match" [ ideny "svc" ] store_org1 "svc";
  idec "man_idec_org_wildcard" [ ideny "svc#*" ] store_org1 "svc";
  idec "man_idec_allow_earliest" [ iallow "svc#org1"; ideny "*" ]
    store_org1 "svc";
  idec "man_idec_other_action"
    [ stmt "provider.use" "svc#org1" "deny" "m" ] store_org1 "svc";
  let store_no_meta =
    store_of [ (1, entry "c1" "svc" true (keyv None)) ]
  in
  idec "man_idec_no_metadata_bare" [ ideny "svc" ] store_no_meta "svc";
  idec "man_idec_no_metadata_account" [ ideny "svc#org1" ] store_no_meta
    "svc";
  (* active_entry selection: active flag, then seq, then id desc *)
  let store_active_wins =
    store_of
      [ (1, entry "c1" "svc" false (org_value "org1"));
        (2, entry "c2" "svc" true (org_value "org2")) ]
  in
  idec "man_idec_active_wins_org2" [ ideny "svc#org2" ] store_active_wins
    "svc";
  idec "man_idec_active_wins_not_org1" [ ideny "svc#org1" ]
    store_active_wins "svc";
  let store_newest_inactive =
    store_of
      [ (1, entry "c1" "svc" false (org_value "org1"));
        (5, entry "c2" "svc" false (org_value "org2")) ]
  in
  idec "man_idec_newest_inactive" [ ideny "svc#org2" ]
    store_newest_inactive "svc";
  let store_id_desc =
    store_of
      [ (3, entry "c1" "svc" true (org_value "org1"));
        (3, entry "c2" "svc" true (org_value "org2")) ]
  in
  idec "man_idec_id_desc_tiebreak" [ ideny "svc#org2" ] store_id_desc "svc";
  let store_other_integration =
    store_of [ (1, entry "c1" "other" true (org_value "org1")) ]
  in
  idec "man_idec_other_integration_bare" [ ideny "svc" ]
    store_other_integration "svc";
  idec "man_idec_other_integration_account" [ ideny "svc#org1" ]
    store_other_integration "svc";
  let store_account_fallback =
    store_of
      [ (1,
         entry "c1" "svc" true
           (keyv
              (Some [ ("orgID", js ""); ("accountID", js "acct7") ]))) ]
  in
  idec "man_idec_account_fallback" [ ideny "svc#acct7" ]
    store_account_fallback "svc"

let () = man_run ()
