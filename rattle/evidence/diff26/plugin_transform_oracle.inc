(* Differential scenario: plugin_transform (slice 26).
   Mirror of plugin_transform_rattle.inc, same labels in
   the same order. Assumes the driver head provides
   p label string (hex), pi label int, pb label bool,
   and the Json + Plugin_transform modules. Every string
   / JSON output goes through p (hex). A raising call
   prints ERR:<Failure payload> (other exceptions print
   the constructor name); a (json, string) result prints
   OK:<to_string> or ERRSTR:<message>. Duplicate-key and
   non-UTF-8 inputs are constructed directly; other JSON
   inputs are parsed from the same text on both sides. *)

open Plugin_transform

let pt_o fields = Json.Object fields
let pt_s s = Json.String s
let pt_n s = Json.Number s
let pt_a items = Json.Array items
let pt_j s = Json.parse_exn s
let pt_pj label value = p label (Json.to_string value)
let pt_pjo label = function
  | None -> p label "None"
  | Some value -> p label ("Some:" ^ Json.to_string value)

let pt_pso label = function
  | None -> p label "None"
  | Some s -> p label ("Some:" ^ s)

let pt_pjl label values = pt_pj label (pt_a values)
let pt_pss label ss = p label (String.concat "," ss)
let pt_pairs label pairs = pt_pj label (pt_o pairs)

let pt_record_json (record : provider_record) =
  pt_o
    ([ ("provider", record.provider); ("models", pt_o record.models) ]
    @
    match record.source_connection with
    | Some connection -> [ ("sourceConnection", connection) ]
    | None -> [])

let pt_prec label record = pt_pj label (pt_record_json record)

let pt_preco label = function
  | None -> p label "None"
  | Some record -> p label ("Some:" ^ Json.to_string (pt_record_json record))

let pt_pprov label (state : provider_state) =
  pt_pj label (pt_o (List.map (fun (id, r) -> (id, pt_record_json r)) state))

let pt_pagent label (state : agent_state) =
  pt_pj label
    (pt_o
       [
         ("agents", pt_o state.agents);
         ( "default",
           match state.default with Some d -> pt_s d | None -> Json.Null );
       ])

let pt_pmodel label (state : model_state) =
  pt_pj label
    (pt_o
       [
         ( "models",
           pt_o (List.map (fun (id, ms) -> (id, pt_o ms)) state.models) );
         ( "defaultModel",
           match state.default_model with
           | Some (pid, mid) ->
               pt_o [ ("providerID", pt_s pid); ("modelID", pt_s mid) ]
           | None -> Json.Null );
         ( "providers",
           pt_o
             (List.map (fun (id, r) -> (id, pt_record_json r)) state.providers) );
       ])

let pt_pdm label = function
  | None -> p label "None"
  | Some (pid, mid) -> p label ("Some:" ^ pid ^ "/" ^ mid)

let pt_err label = function
  | Failure msg -> p label ("ERR:" ^ msg)
  | Invalid_argument _ -> p label "ERR:Invalid_argument"
  | Not_found -> p label "ERR:Not_found"
  | Division_by_zero -> p label "ERR:Division_by_zero"
  | Stack_overflow -> p label "ERR:Stack_overflow"
  | _ -> p label "ERR:Other"

let pt_try label f =
  match f () with () -> p label "OK" | exception e -> pt_err label e

let pt_res label = function
  | Ok value -> p label ("OK:" ^ Json.to_string value)
  | Error msg -> p label ("ERRSTR:" ^ msg)

let pt_try_res label f =
  match f () with
  | result -> pt_res label result
  | exception e -> pt_err label e

(* Registry reads: one line, OK:<state json> or ERR:<payload>. *)
let pt_reg_agents label registry =
  match registry_agents registry with
  | state ->
      p label
        ("OK:"
        ^ Json.to_string
            (pt_o
               [
                 ("agents", pt_o state.agents);
                 ( "default",
                   match state.default with
                   | Some d -> pt_s d
                   | None -> Json.Null );
               ]))
  | exception e -> pt_err label e

let pt_reg_commands label registry =
  match registry_commands registry with
  | state -> p label ("OK:" ^ Json.to_string (pt_o state))
  | exception e -> pt_err label e

let pt_reg_skills label registry =
  match registry_skills registry with
  | state -> p label ("OK:" ^ Json.to_string (pt_o state))
  | exception e -> pt_err label e

let pt_reg_providers label registry =
  match registry_providers registry with
  | state ->
      p label
        ("OK:"
        ^ Json.to_string
            (pt_o (List.map (fun (id, r) -> (id, pt_record_json r)) state)))
  | exception e -> pt_err label e

let pt_reg_models label registry =
  match registry_models registry with
  | state ->
      p label
        ("OK:"
        ^ Json.to_string
            (pt_o
               [
                 ( "models",
                   pt_o
                     (List.map (fun (id, ms) -> (id, pt_o ms)) state.models) );
                 ( "defaultModel",
                   match state.default_model with
                   | Some (pid, mid) ->
                       pt_o [ ("providerID", pt_s pid); ("modelID", pt_s mid) ]
                   | None -> Json.Null );
                 ( "providers",
                   pt_o
                     (List.map
                        (fun (id, r) -> (id, pt_record_json r))
                        state.providers) );
               ]))
  | exception e -> pt_err label e

let pt_reg_seed label registry =
  match registry_seed_json registry with
  | value -> p label ("OK:" ^ Json.to_string value)
  | exception e -> pt_err label e

let pt_print_registry label registry =
  pt_reg_agents (label ^ ".agents") registry;
  pt_reg_commands (label ^ ".commands") registry;
  pt_reg_skills (label ^ ".skills") registry;
  pt_reg_providers (label ^ ".providers") registry;
  pt_reg_models (label ^ ".models") registry;
  pt_pss (label ^ ".events") (registry_events registry)

let pt_full_seed =
  pt_j
    {|{"agent":{"agents":{"build":{"id":"build"},"plan":{"id":"plan","mode":"primary"}},"default":"plan"},"command":{"c1":{"name":"c1","description":"d1","extra":"seed-kept"}},"skill":{"s1":{"id":"s1"}},"provider":{"p1":{"provider":{"id":"p1"},"models":{"m1":{"id":"m1"}},"sourceConnection":{"kind":"oauth"}},"p2":{"provider":{"id":"p2"},"models":{}}},"model":{"models":{"p1":{"m1":{"id":"m1","providerID":"p1"}}},"defaultModel":{"providerID":"p1","modelID":"m1"},"providers":{"bogus":{"provider":{"id":"bogus"}}}}}|}

let plugin_transform_run () =
  (* ---- field / string_field / set_field / clone ---- *)
  let dup = pt_o [ ("a", pt_n "1"); ("a", pt_n "2"); ("b", pt_n "3") ] in
  pt_pjo "fld01" (field "a" dup);
  pt_pjo "fld02" (field "b" dup);
  pt_pjo "fld03" (field "z" dup);
  pt_pjo "fld04" (field "a" (pt_a [ pt_o [ ("a", pt_n "1") ] ]));
  pt_pjo "fld05" (field "a" (pt_s "a"));
  pt_pjo "fld06" (field "a" Json.Null);
  pt_pjo "fld07" (field "a" (pt_n "1"));
  pt_pjo "fld08" (field "a" (Json.Bool true));
  pt_pso "fld09"
    (string_field "a" (pt_o [ ("a", pt_s "first"); ("a", pt_s "second") ]));
  pt_pso "fld10"
    (string_field "a" (pt_o [ ("a", pt_n "1"); ("a", pt_s "second") ]));
  pt_pso "fld11" (string_field "a" (pt_o [ ("a", Json.Null) ]));
  pt_pso "fld12" (string_field "a" (pt_a []));
  pt_pso "fld13" (string_field "a" (pt_o []));
  pt_pj "fld14"
    (set_field "a" (pt_n "9")
       (pt_o [ ("b", pt_n "1"); ("a", pt_n "2"); ("c", pt_n "3"); ("a", pt_n "4") ]));
  pt_pj "fld15" (set_field "z" (pt_n "9") (pt_j {|{"b":1,"c":2}|}));
  pt_pj "fld16" (set_field "z" (pt_n "9") (pt_o []));
  pt_pj "fld17" (set_field "a" (pt_n "9") (pt_a [ pt_n "1" ]));
  pt_pj "fld18" (set_field "a" (pt_n "9") (pt_s "x"));
  pt_pj "fld19" (set_field "a" (pt_n "9") (pt_n "1"));
  pt_pj "fld20" (set_field "a" (pt_n "9") Json.Null);
  pt_pj "fld21" (set_field "a" (pt_n "9") (Json.Bool true));
  pt_pj "cln01" (clone dup);
  pt_pj "cln02"
    (clone
       (pt_o
          [
            ("x", pt_o [ ("k", pt_n "1"); ("y", pt_n "0"); ("k", pt_n "2") ]);
            ("x", pt_s "last");
          ]));
  pt_pj "cln03" (clone (pt_a [ pt_o [ ("k", pt_n "1"); ("k", pt_n "2") ] ]));
  pt_pj "cln04" (clone (pt_n "1.50e+03"));
  pt_pj "cln05" (clone (pt_n "-0"));
  pt_pj "cln06" (clone (pt_n "1E-9"));
  pt_pj "cln07" (clone (pt_n "0.1000"));
  pt_pj "cln08" (clone (pt_n "01"));
  pt_pj "cln09" (clone (pt_n "abc"));
  let bad = pt_n "abc" in
  pb "cln10" (clone bad == bad);
  pt_pj "cln11" (clone (pt_n ""));
  pt_pj "cln12"
    (pt_a [ clone Json.Null; clone (Json.Bool false); clone (pt_s "s") ]);
  let escaped = pt_j {|"\u0041\/\u00e9\ud83d\ude00\n\t"|} in
  pt_pj "cln13" escaped;
  pt_pj "cln14" (clone escaped);
  pt_pj "cln15" (clone (pt_s "a\nb\tc\rd\be\012f\x01g\x1fh\x7fi\"j\\k/l"));
  pt_pj "cln16" (clone (pt_s "\\u0041"));
  let non_utf8 = pt_s "\xff\xfe\x80abc\xc3\x28\xe2\x82" in
  pt_pj "cln17" non_utf8;
  pt_pj "cln18" (clone non_utf8);
  pb "cln19" (clone non_utf8 = non_utf8);
  pt_pj "cln20" (clone (pt_o [ ("\xffkey", pt_n "1"); ("\xffkey", pt_n "2") ]));
  pt_pj "cln21" (clone (pt_s "\xc3\xa9\xf0\x9f\x98\x80"));
  pt_pj "cln22" (clone (pt_j {|{"a":[1,{"b":2}],"c":null}|}));
  (* ---- agent editor ---- *)
  let editor, get =
    agent_editor
      {
        agents =
          [
            ("a", pt_o [ ("id", pt_s "a"); ("v", pt_n "1"); ("v", pt_n "2") ]);
            ("b", pt_j {|{"id":"b"}|});
            ("a", pt_j {|{"id":"a2","v":3}|});
          ];
        default = Some "b";
      }
  in
  pt_pjl "agt01" (editor.agent_list ());
  pt_pjo "agt02" (editor.agent_get "a");
  pt_pjo "agt03" (editor.agent_get "z");
  let seen = ref Json.Null in
  let calls = ref 0 in
  editor.agent_update "a" (fun current ->
      incr calls;
      seen := current;
      pt_o [ ("id", pt_s "WRONG"); ("x", pt_n "1"); ("id", pt_s "also-wrong") ]);
  pt_pj "agt04" !seen;
  pi "agt05" !calls;
  pt_pagent "agt06" (get ());
  editor.agent_update "c" (fun current ->
      seen := current;
      pt_j {|{"name":"see","id":"WRONG"}|});
  pt_pj "agt07" !seen;
  pt_pagent "agt08" (get ());
  editor.agent_update "d" (fun _ -> pt_s "not-object");
  editor.agent_update "e" (fun _ -> pt_a [ pt_n "1" ]);
  editor.agent_update "b" (fun _ -> Json.Null);
  pt_pagent "agt09" (get ());
  pt_pjo "agt10" (editor.agent_get "b");
  editor.agent_default (Some "no-such-agent");
  pt_pagent "agt11" (get ());
  editor.agent_default None;
  pt_pagent "agt12" (get ());
  editor.agent_remove "a";
  pt_pagent "agt13" (get ());
  editor.agent_remove "missing";
  pt_pagent "agt14" (get ());
  pt_try "agt15" (fun () ->
      editor.agent_update "new" (fun _ -> failwith "agent-boom"));
  pt_pagent "agt16" (get ());
  pt_pjl "agt17" (editor.agent_list ());
  pt_pagent "agt18" empty_agents;
  (* ---- selectable / selected_default / list_sorted ---- *)
  let sel label value = pb label (selectable value) in
  sel "sel01" (pt_o []);
  sel "sel02" (pt_j {|{"mode":"primary"}|});
  sel "sel03" (pt_j {|{"mode":"subagent"}|});
  sel "sel04" (pt_j {|{"mode":"Subagent"}|});
  sel "sel05" (pt_j {|{"mode":1}|});
  sel "sel06" (pt_o [ ("mode", pt_s "subagent"); ("mode", pt_s "primary") ]);
  sel "sel07" (pt_o [ ("mode", pt_s "primary"); ("mode", pt_s "subagent") ]);
  sel "sel08" (pt_j {|{"hidden":true}|});
  sel "sel09" (pt_j {|{"hidden":false}|});
  sel "sel10" (pt_j {|{"hidden":"true"}|});
  sel "sel11" (pt_j {|{"hidden":1}|});
  sel "sel12" (pt_j {|{"hidden":null}|});
  sel "sel13" (pt_o [ ("hidden", Json.Bool true); ("hidden", Json.Bool false) ]);
  sel "sel14" (pt_s "x");
  sel "sel15" Json.Null;
  sel "sel16" (pt_a []);
  let agent id fields = (id, pt_o (("id", pt_s id) :: fields)) in
  let state agents default = { agents; default } in
  let build = agent "build" [] in
  let plan = agent "plan" [] in
  let sub = agent "sub" [ ("mode", pt_s "subagent") ] in
  let hid = agent "hid" [ ("hidden", Json.Bool true) ] in
  pt_pjo "sel17" (agent_selected_default (state [ build; plan ] (Some "plan")));
  pt_pjo "sel18" (agent_selected_default (state [ sub; build ] (Some "sub")));
  pt_pjo "sel19" (agent_selected_default (state [ hid; build ] (Some "hid")));
  pt_pjo "sel20"
    (agent_selected_default (state [ plan; build ] (Some "ghost")));
  pt_pjo "sel21" (agent_selected_default (state [ plan; build ] None));
  pt_pjo "sel22"
    (agent_selected_default
       (state [ agent "build" [ ("mode", pt_s "subagent") ]; sub; plan ] None));
  pt_pjo "sel23"
    (agent_selected_default
       (state [ agent "build" [ ("hidden", Json.Bool true) ]; hid; plan ] None));
  pt_pjo "sel24" (agent_selected_default (state [ sub; hid ] (Some "sub")));
  pt_pjo "sel25" (agent_selected_default (state [] (Some "build")));
  pt_pjo "sel26"
    (agent_selected_default
       (state [ agent "x" [ ("mode", pt_s "subagent") ]; agent "x" []; build ]
          (Some "x")));
  pt_pjo "sel27"
    (agent_selected_default
       (state [ plan; agent "build" [ ("hidden", Json.Bool true) ] ]
          (Some "build")));
  pt_pjl "sel28" (agent_list_sorted (state [ plan; build; sub ] None));
  pt_pjl "sel29" (agent_list_sorted (state [ build; plan; sub ] (Some "plan")));
  pt_pjl "sel30" (agent_list_sorted (state [ sub; hid ] None));
  pt_pjl "sel31" (agent_list_sorted (state [] None));
  pt_pjl "sel32"
    (agent_list_sorted
       (state
          [
            ("build", pt_j {|{"mode":"primary"}|});
            ("noid", pt_j {|{"mode":"primary"}|});
            plan;
            ("raw", pt_s "not-object");
          ]
          None));
  pt_pjl "sel33"
    (agent_list_sorted
       (state
          [ agent "build" [ ("v", pt_n "1") ]; plan; agent "build" [ ("v", pt_n "2") ] ]
          None));
  pt_pjl "sel34"
    (agent_list_sorted
       (state
          [ ("build", pt_j {|{"id":"zzz"}|}); agent "zzz" []; agent "build" [] ]
          None));
  pt_pjl "sel35"
    (agent_list_sorted
       (state [ ("build", pt_s "raw"); plan; ("x", Json.Null) ] None));
  (* ---- command editor ---- *)
  let editor, get =
    command_editor
      [
        ("old", pt_j {|{"name":"old","description":"d0"}|});
        ("dup", pt_j {|{"name":"dup","v":1}|});
        ("dup", pt_j {|{"name":"dup","v":2}|});
      ]
  in
  editor.command_add (pt_j {|{"description":"no name"}|});
  editor.command_add (pt_j {|{"name":1}|});
  editor.command_add (pt_j {|{"name":null}|});
  editor.command_add (pt_s "raw");
  editor.command_add (pt_a [ pt_j {|{"name":"in-array"}|} ]);
  pt_pairs "cmd01" (get ());
  editor.command_add
    (pt_j {|{"name":"new","description":"desc","extra":1,"template":"dropped"}|});
  pt_pairs "cmd02" (get ());
  editor.command_add (pt_j {|{"name":"nodesc","extra":1}|});
  editor.command_add (pt_j {|{"name":"objdesc","description":{"x":1}}|});
  editor.command_add (pt_j {|{"name":"nulldesc","description":null}|});
  editor.command_add (pt_j {|{"name":"arrdesc","description":[1]}|});
  editor.command_add (pt_j {|{"name":"booldesc","description":false}|});
  pt_pairs "cmd03" (get ());
  editor.command_add
    (pt_o
       [
         ("name", pt_s "dupdesc");
         ("description", pt_s "first");
         ("description", pt_s "second");
       ]);
  editor.command_add
    (pt_o [ ("name", pt_s "first-name"); ("name", pt_s "second-name") ]);
  editor.command_add (pt_o [ ("name", pt_n "1"); ("name", pt_s "blocked") ]);
  pt_pairs "cmd04" (get ());
  editor.command_add (pt_j {|{"name":"old","description":"replaced"}|});
  pt_pairs "cmd05" (get ());
  editor.command_add (pt_j {|{"name":"dup"}|});
  pt_pairs "cmd06" (get ());
  p "cmd07" (command_not_found "xyz");
  p "cmd08" (command_not_found "");
  (* ---- skill editor ---- *)
  let editor, get =
    skill_editor
      [
        ("s1", pt_j {|{"id":"s1","content":"c1"}|});
        ( "dup",
          pt_o
            [ ("id", pt_s "dup"); ("content", pt_s "a"); ("content", pt_s "b") ] );
        ("dup", pt_j {|{"id":"dup","content":"c"}|});
      ]
  in
  pt_pjl "skl01" (editor.skill_list ());
  pt_pjo "skl02" (editor.skill_get "dup");
  pt_pjo "skl03" (editor.skill_get "z");
  editor.skill_add (pt_j {|{"content":"no id"}|});
  editor.skill_add (pt_j {|{"id":1,"content":"x"}|});
  editor.skill_add (pt_s "raw");
  pt_pairs "skl04" (get ());
  editor.skill_add (pt_j {|{"id":"nocontent","extra":1}|});
  pt_pairs "skl05" (get ());
  editor.skill_add (pt_j {|{"id":"numcontent","content":5,"x":1}|});
  editor.skill_add (pt_j {|{"id":"nullcontent","content":null}|});
  editor.skill_add (pt_j {|{"id":"objcontent","content":{"x":1}}|});
  pt_pairs "skl06" (get ());
  editor.skill_add (pt_j {|{"extra":1,"id":"kept","content":"body"}|});
  pt_pairs "skl07" (get ());
  editor.skill_add (pt_j {|{"id":"s1","content":"replaced"}|});
  pt_pairs "skl08" (get ());
  editor.skill_add (pt_j {|{"id":"dup"}|});
  pt_pairs "skl09" (get ());
  let calls = ref 0 in
  editor.skill_update "absent" (fun current ->
      incr calls;
      current);
  pi "skl10" !calls;
  pt_pairs "skl11" (get ());
  let seen = ref Json.Null in
  editor.skill_update "kept" (fun current ->
      incr calls;
      seen := current;
      pt_j {|{"id":"WRONG","content":"new"}|});
  pt_pj "skl12" !seen;
  pt_pairs "skl13" (get ());
  editor.skill_update "dup" (fun _ ->
      incr calls;
      pt_s "raw-skill");
  pi "skl14" !calls;
  pt_pairs "skl15" (get ());
  pt_try "skl16" (fun () ->
      editor.skill_update "s1" (fun _ -> failwith "skill-boom"));
  pt_pairs "skl17" (get ());
  editor.skill_remove "dup";
  pt_pairs "skl18" (get ());
  editor.skill_remove "missing";
  pt_pairs "skl19" (get ());
  (* ---- provider editor ---- *)
  let editor, get = provider_editor [] in
  pt_preco "prv01" (editor.provider_get "p1");
  pt_pjl "prv02" (List.map pt_record_json (editor.provider_list ()));
  editor.provider_models_remove "p1" "m1";
  pt_pprov "prv03" (get ());
  pt_pj "prv04" (empty_provider "px");
  pt_pairs "prv05"
    (index_models
       [
         pt_o [ ("id", pt_s "m1"); ("v", pt_n "1"); ("v", pt_n "2") ];
         pt_j {|{"name":"no id"}|};
         pt_j {|{"id":3}|};
         pt_s "raw";
         pt_j {|{"id":"m1","v":9}|};
       ]);
  let seen = ref Json.Null in
  editor.provider_update "p1" (fun current ->
      seen := current;
      pt_j {|{"name":"P1","id":"WRONG"}|});
  pt_pj "prv06" !seen;
  pt_pprov "prv07" (get ());
  editor.provider_models_set "p2"
    [
      pt_o [ ("id", pt_s "m1"); ("v", pt_n "1"); ("v", pt_n "2") ];
      pt_j {|{"name":"no id"}|};
      pt_j {|{"id":3}|};
      pt_s "raw";
      pt_j {|{"id":"m1","v":9}|};
      pt_j {|{"id":"m2"}|};
    ];
  pt_pprov "prv08" (get ());
  editor.provider_models_update "p3" "m1" (fun current ->
      seen := current;
      current);
  pt_pj "prv09" !seen;
  pt_pprov "prv10" (get ());
  editor.provider_models_update "p3" "m2" (fun _ ->
      pt_j {|{"providerID":"changed","id":"WRONG","x":1}|});
  pt_pprov "prv11" (get ());
  editor.provider_models_set "p3"
    [ pt_j {|{"id":"bare","x":1}|}; pt_j {|{"id":"withpid","providerID":"orig"}|} ];
  editor.provider_models_update "p3" "bare" (fun current -> current);
  editor.provider_models_update "p3" "withpid" (fun _ -> pt_j {|{"id":"withpid"}|});
  pt_pprov "prv12" (get ());
  editor.provider_models_update "p3" "bare" (fun _ -> pt_s "raw-model");
  pt_pprov "prv13" (get ());
  editor.provider_models_remove "p3" "withpid";
  editor.provider_models_remove "p3" "missing-model";
  editor.provider_models_remove "ghost" "m1";
  pt_pprov "prv14" (get ());
  let add_raw provider =
    editor.provider_add { provider; models = []; source_connection = None }
  in
  add_raw (pt_j {|{"name":"no id"}|});
  add_raw (pt_j {|{"id":1}|});
  add_raw (pt_s "raw");
  add_raw Json.Null;
  pt_pprov "prv15" (get ());
  editor.provider_add
    {
      provider = pt_o [ ("id", pt_s "p4"); ("v", pt_n "1"); ("v", pt_n "2") ];
      models =
        [ ("m1", pt_o [ ("id", pt_s "m1"); ("v", pt_n "1"); ("v", pt_n "2") ]) ];
      source_connection = Some (pt_j {|{"kind":"oauth"}|});
    };
  pt_pprov "prv16" (get ());
  editor.provider_add
    {
      provider = pt_j {|{"id":"p1","name":"replaced"}|};
      models = [];
      source_connection = None;
    };
  pt_pprov "prv17" (get ());
  editor.provider_remove "p2";
  editor.provider_remove "missing";
  pt_pprov "prv18" (get ());
  pt_try "prv19" (fun () ->
      editor.provider_update "boom" (fun _ -> failwith "provider-boom"));
  pt_pprov "prv20" (get ());
  pt_preco "prv21" (editor.provider_get "boom");
  pt_try "prv22" (fun () ->
      editor.provider_models_update "boom2" "m1" (fun _ ->
          failwith "models-boom"));
  pt_pprov "prv23" (get ());
  pt_try "prv24" (fun () ->
      editor.provider_update "p1" (fun _ -> failwith "provider-boom2"));
  pt_preco "prv25" (editor.provider_get "p1");
  pt_try "prv26" (fun () ->
      editor.provider_models_update "p4" "m1" (fun _ ->
          failwith "models-boom2"));
  pt_preco "prv27" (editor.provider_get "p4");
  pt_pjl "prv28" (List.map pt_record_json (editor.provider_list ()));
  (* duplicate provider / model keys *)
  let record id v models =
    {
      provider = pt_o [ ("id", pt_s id); ("v", pt_n v) ];
      models;
      source_connection = None;
    }
  in
  let editor, get =
    provider_editor
      [
        ("p", record "p" "1" [ ("m1", pt_j {|{"id":"m1"}|}) ]);
        ("q", record "q" "0" []);
        ("p", record "p" "2" [ ("m2", pt_j {|{"id":"m2"}|}) ]);
      ]
  in
  pt_preco "prv29" (editor.provider_get "p");
  editor.provider_update "p" (fun current ->
      set_field "touched" (Json.Bool true) current);
  pt_pprov "prv30" (get ());
  editor.provider_models_set "p" [ pt_j {|{"id":"only"}|} ];
  pt_pprov "prv31" (get ());
  editor.provider_models_remove "p" "only";
  pt_pprov "prv32" (get ());
  editor.provider_add (record "p" "9" []);
  pt_pprov "prv33" (get ());
  editor.provider_remove "p";
  pt_pprov "prv34" (get ());
  let editor2, get2 =
    provider_editor
      [
        ( "p",
          record "p" "1"
            [
              ("m", pt_j {|{"id":"m","v":1}|});
              ("n", pt_j {|{"id":"n"}|});
              ("m", pt_j {|{"id":"m","v":2}|});
            ] );
      ]
  in
  let calls = ref 0 in
  editor2.provider_models_update "p" "m" (fun current ->
      incr calls;
      set_field "touched" (Json.Bool true) current);
  pi "prv35" !calls;
  pt_pprov "prv36" (get2 ());
  editor2.provider_models_remove "p" "m";
  pt_pprov "prv37" (get2 ());
  (* ---- model editor ---- *)
  let provider_record id =
    { provider = pt_o [ ("id", pt_s id) ]; models = []; source_connection = None }
  in
  let editor, get =
    model_editor
      {
        models =
          [
            ( "p1",
              [
                ( "m1",
                  pt_o [ ("id", pt_s "m1"); ("v", pt_n "1"); ("v", pt_n "2") ] );
                ("m2", pt_j {|{"id":"m2"}|});
                ("m1", pt_j {|{"id":"m1","v":3}|});
              ] );
            ("p2", [ ("m3", pt_j {|{"id":"m3"}|}) ]);
            ("p1", [ ("mx", pt_j {|{"id":"mx"}|}) ]);
          ];
        default_model = Some ("p1", "m1");
        providers = [ ("p1", provider_record "p1"); ("p9", provider_record "p9") ];
      }
  in
  pt_pjl "mdl01" (editor.model_list (Some "p1"));
  pt_pjl "mdl02" (editor.model_list (Some "ghost"));
  pt_pjl "mdl03" (editor.model_list None);
  pt_pjo "mdl04" (editor.model_get "p1" "m1");
  pt_pjo "mdl05" (editor.model_get "ghost" "m1");
  pt_pjo "mdl06" (editor.model_get "p1" "ghost");
  pt_pdm "mdl07" (editor.model_default_get ());
  let calls = ref 0 in
  editor.model_update "ghost" "m1" (fun current ->
      incr calls;
      current);
  pi "mdl08" !calls;
  pt_pmodel "mdl09" (get ());
  let seen = ref Json.Null in
  editor.model_update "p2" "new" (fun current ->
      seen := current;
      current);
  pt_pj "mdl10" !seen;
  pt_pmodel "mdl11" (get ());
  editor.model_update "p2" "m3" (fun _ ->
      pt_j {|{"id":"WRONG","providerID":"WRONG","x":1}|});
  pt_pmodel "mdl12" (get ());
  editor.model_update "p2" "new" (fun _ -> pt_s "raw-model");
  pt_pmodel "mdl13" (get ());
  editor.model_update "p1" "m1" (fun current ->
      incr calls;
      set_field "touched" (Json.Bool true) current);
  pi "mdl14" !calls;
  pt_pmodel "mdl15" (get ());
  editor.model_remove "p1" "m1";
  pt_pmodel "mdl16" (get ());
  editor.model_remove "ghost" "m1";
  editor.model_remove "p2" "missing";
  pt_pmodel "mdl17" (get ());
  editor.model_default_set "ghost" "whatever";
  pt_pdm "mdl18" (editor.model_default_get ());
  pt_pjl "mdl19" (List.map pt_record_json (editor.model_provider_list ()));
  pt_preco "mdl20" (editor.model_provider_get "p9");
  pt_preco "mdl21" (editor.model_provider_get "p2");
  pt_try "mdl22" (fun () ->
      editor.model_update "p2" "m3" (fun _ -> failwith "model-boom"));
  pt_pmodel "mdl23" (get ());
  (* ---- generic replayable registry ---- *)
  let initial_calls = ref 0 in
  let log = ref [] in
  let reg =
    registry (fun () ->
        incr initial_calls;
        ref [])
  in
  pi "reg01" !initial_calls;
  let dispose_a =
    register reg (fun editor ->
        log := !log @ [ "a" ];
        editor := !editor @ [ "a" ])
  in
  let dispose_b =
    register reg (fun editor ->
        log := !log @ [ "b" ];
        editor := !editor @ [ "b" ])
  in
  pi "reg02" !initial_calls;
  pt_pss "reg03" !log;
  pt_pss "reg04" !(rebuild reg);
  pt_pss "reg05" !log;
  pt_pss "reg06" !(rebuild reg);
  pt_pss "reg07" !log;
  pi "reg08" !initial_calls;
  pt_pss "reg09" !(reload reg);
  pt_pss "reg10" !log;
  dispose_a ();
  pt_pss "reg11" !(rebuild reg);
  dispose_a ();
  pt_pss "reg12" !(rebuild reg);
  let dispose_c =
    register reg (fun editor ->
        log := !log @ [ "c" ];
        editor := !editor @ [ "c" ])
  in
  pt_pss "reg13" !(rebuild reg);
  dispose_b ();
  dispose_c ();
  pt_pss "reg14" !(rebuild reg);
  pt_pss "reg15" !log;
  let log2 = ref [] in
  let reg2 = registry (fun () -> ref []) in
  let _dispose_first =
    register reg2 (fun editor ->
        log2 := !log2 @ [ "first" ];
        editor := !editor @ [ "first" ])
  in
  let dispose_boom =
    register reg2 (fun _ ->
        log2 := !log2 @ [ "boom" ];
        failwith "registry-boom")
  in
  let _dispose_never =
    register reg2 (fun editor ->
        log2 := !log2 @ [ "never" ];
        editor := !editor @ [ "never" ])
  in
  pt_try "reg16" (fun () -> ignore (rebuild reg2));
  pt_pss "reg17" !log2;
  pt_try "reg18" (fun () -> ignore (rebuild reg2));
  pt_pss "reg19" !log2;
  dispose_boom ();
  pt_pss "reg20" !(rebuild reg2);
  pt_pss "reg21" !log2;
  let reg3 = registry (fun () -> ref []) in
  let callback editor = editor := !editor @ [ "x" ] in
  let dispose_first = register reg3 callback in
  let _dispose_second = register reg3 callback in
  pt_pss "reg22" !(rebuild reg3);
  dispose_first ();
  pt_pss "reg23" !(rebuild reg3);
  dispose_first ();
  pt_pss "reg24" !(rebuild reg3);
  (* ---- method tables / not_found / reverse_handler ---- *)
  pt_pss "rev01" session_methods;
  pt_pss "rev02" session_form_methods;
  pt_pss "rev03" session_instruction_methods;
  pt_pss "rev04" credential_methods;
  pt_res "rev05" (not_found "Agent" "x1");
  pt_res "rev06" (not_found "Provider" "");
  let log = ref [] in
  let note entry = log := !log @ [ entry ] in
  let client =
    {
      session =
        (fun name params ->
          note ("session:" ^ name ^ ":" ^ Json.to_string params);
          Ok (pt_o [ ("via", pt_s ("session." ^ name)); ("params", params) ]));
      credential_activate =
        (fun params ->
          note ("credential.activate:" ^ Json.to_string params);
          Ok (pt_j {|{"via":"credential.activate"}|}));
      agent_list =
        (fun params ->
          note ("agent.list:" ^ Json.to_string params);
          Ok (pt_a [ pt_s "agent-list" ]));
      agent_get =
        (fun id ->
          note ("agent.get:" ^ id);
          Ok (pt_o [ ("id", pt_s id) ]));
      provider_list =
        (fun () ->
          note "provider.list";
          Ok (pt_a [ pt_s "provider-list" ]));
      provider_get =
        (fun id ->
          note ("provider.get:" ^ id);
          Ok (pt_o [ ("id", pt_s id) ]));
      model_list =
        (fun params ->
          note ("model.list:" ^ Json.to_string params);
          Ok (pt_a [ pt_s "model-list" ]));
      model_default =
        (fun () ->
          note "model.default";
          Ok (pt_j {|{"providerID":"p","modelID":"m"}|}));
      command_list =
        (fun () ->
          note "command.list";
          Ok (pt_a [ pt_s "command-list" ]));
      reload =
        (fun domain ->
          note ("reload:" ^ domain);
          Ok (pt_o [ ("reloaded", pt_s domain) ]));
    }
  in
  let call label method_name params =
    log := [];
    pt_try_res label (fun () -> reverse_handler client method_name params);
    pt_pss (label ^ ".log") !log
  in
  List.iter
    (fun name -> call ("rev.s." ^ name) ("session." ^ name) (pt_j {|{"x":1}|}))
    session_methods;
  call "rev10" "session.command" (pt_j {|{"name":"foo","other":1}|});
  call "rev11" "session.command"
    (pt_o
       [ ("command", pt_s "old"); ("name", pt_s "foo"); ("command", pt_s "older") ]);
  call "rev12" "session.command" (pt_j {|{"command":"kept","other":1}|});
  call "rev13" "session.command" (pt_j {|{"name":7}|});
  call "rev14" "session.command" (pt_j {|{"name":null}|});
  call "rev15" "session.command" (pt_j {|{"name":{"n":1}}|});
  call "rev16" "session.command" (pt_a [ pt_j {|{"name":"foo"}|} ]);
  call "rev17" "session.command" (pt_s "name=foo");
  call "rev18" "session.command" Json.Null;
  call "rev19" "session.command"
    (pt_o [ ("name", pt_s "first"); ("name", pt_s "second") ]);
  call "rev20" "session.bogus" (pt_o []);
  call "rev21" "session.List" (pt_o []);
  call "rev22" "session." (pt_o []);
  List.iter
    (fun name ->
      call ("rev.f." ^ name) ("session.form." ^ name) (pt_j {|{"x":1}|}))
    session_form_methods;
  call "rev30" "session.form.bogus" (pt_o []);
  call "rev31" "session.form" (pt_o []);
  call "rev32" "session.form.list.extra" (pt_o []);
  List.iter
    (fun name ->
      call ("rev.i." ^ name) ("session.instructions.entry." ^ name)
        (pt_j {|{"x":1}|}))
    session_instruction_methods;
  call "rev40" "session.instructions.entry.bogus" (pt_o []);
  call "rev41" "session.instructions.list" (pt_o []);
  call "rev42" "session.instructions.entry" (pt_o []);
  call "rev43" "session.instructions.entry.list.extra" (pt_o []);
  call "rev50" "credential.activate" (pt_j {|{"id":"c1"}|});
  call "rev51" "credential.bogus" (pt_o []);
  call "rev52" "credential.activate.extra" (pt_o []);
  call "rev53" "credential" (pt_o []);
  call "rev60" "agent.list" (pt_j {|{"x":1}|});
  call "rev61" "agent.get" (pt_j {|{"agentID":"a1"}|});
  call "rev62" "agent.get" (pt_o []);
  call "rev63" "agent.get" (pt_j {|{"agentID":1}|});
  call "rev64" "agent.get" (pt_s "a1");
  call "rev65" "agent.get"
    (pt_o [ ("agentID", pt_n "1"); ("agentID", pt_s "a2") ]);
  call "rev66" "agent.bogus" (pt_o []);
  call "rev67" "provider.list" (pt_j {|{"x":1}|});
  call "rev68" "provider.get" (pt_j {|{"providerID":"p1"}|});
  call "rev69" "provider.get" (pt_o []);
  call "rev70" "provider.get" (pt_j {|{"providerID":true}|});
  call "rev71" "provider.get" Json.Null;
  call "rev72" "provider.bogus" (pt_o []);
  call "rev73" "model.list" (pt_j {|{"providerID":"p1"}|});
  call "rev74" "model.default" (pt_j {|{"x":1}|});
  call "rev75" "model.bogus" (pt_o []);
  call "rev76" "command.list" (pt_j {|{"x":1}|});
  call "rev77" "command.bogus" (pt_o []);
  List.iter
    (fun domain -> call ("rev.r." ^ domain) (domain ^ ".reload") (pt_o []))
    [ "agent"; "command"; "provider"; "model"; "skill"; "session"; "bogus" ];
  call "rev80" "reload" (pt_o []);
  call "rev81" "agent.reload.extra" (pt_o []);
  call "rev82" "" (pt_o []);
  call "rev83" "." (pt_o []);
  call "rev84" "agent." (pt_o []);
  call "rev85" ".list" (pt_o []);
  call "rev86" "agent.list." (pt_o []);
  call "rev87" "a.b.c" (pt_o []);
  call "rev88" ".." (pt_o []);
  call "rev89" "session..list" (pt_o []);
  call "rev90" "session.form..list" (pt_o []);
  let error_client =
    {
      client with
      session = (fun _ _ -> Error "client-session-error");
      agent_list = (fun _ -> Error "client-agent-error");
      reload = (fun _ -> Error "client-reload-error");
    }
  in
  pt_try_res "rev91" (fun () ->
      reverse_handler error_client "session.list" (pt_o []));
  pt_try_res "rev92" (fun () ->
      reverse_handler error_client "agent.list" (pt_o []));
  pt_try_res "rev93" (fun () ->
      reverse_handler error_client "model.reload" (pt_o []));
  let throwing_client =
    {
      client with
      session = (fun _ _ -> failwith "client-session-boom");
      reload = (fun _ -> failwith "client-reload-boom");
      agent_get = (fun _ -> failwith "client-agent-boom");
      credential_activate = (fun _ -> failwith "client-credential-boom");
    }
  in
  pt_try_res "rev94" (fun () ->
      reverse_handler throwing_client "session.list" (pt_o []));
  pt_try_res "rev95" (fun () ->
      reverse_handler throwing_client "agent.reload" (pt_o []));
  pt_try_res "rev96" (fun () ->
      reverse_handler throwing_client "agent.get" (pt_j {|{"agentID":"a1"}|}));
  pt_try_res "rev97" (fun () ->
      reverse_handler throwing_client "credential.activate" (pt_o []));
  (* ---- seed parsing ---- *)
  pt_pagent "seed01"
    (agent_state_of_json
       (pt_o
          [
            ( "agents",
              pt_a
                [
                  pt_o [ ("id", pt_s "a"); ("v", pt_n "1"); ("v", pt_n "2") ];
                  pt_j {|{"name":"no id"}|};
                  pt_j {|{"id":3}|};
                  pt_s "raw";
                  pt_j {|{"id":"a","v":9}|};
                ] );
            ("default", pt_s "a");
          ]));
  pt_pagent "seed02"
    (agent_state_of_json
       (pt_o
          [
            ( "agents",
              pt_o
                [
                  ("key1", pt_j {|{"id":"other"}|});
                  ("key2", pt_s "raw");
                  ("key1", Json.Null);
                ] );
            ("default", pt_s "key1");
          ]));
  pt_pagent "seed03"
    (agent_state_of_json (pt_j {|{"agents":"x","default":"a"}|}));
  pt_pagent "seed04" (agent_state_of_json (pt_j {|{"default":"a"}|}));
  pt_pagent "seed05"
    (agent_state_of_json (pt_j {|{"agents":[],"default":1}|}));
  pt_pagent "seed06" (agent_state_of_json (pt_j {|{"default":null}|}));
  pt_pagent "seed07"
    (agent_state_of_json (pt_o [ ("default", pt_n "1"); ("default", pt_s "a") ]));
  pt_pagent "seed08" (agent_state_of_json (pt_a []));
  pt_pagent "seed09" (agent_state_of_json (pt_s "x"));
  pt_pagent "seed10" (agent_state_of_json Json.Null);
  pt_pairs "seed11"
    (command_state_of_json
       (pt_a
          [
            pt_j {|{"name":"c1","extra":1}|};
            pt_j {|{"description":"no name"}|};
            pt_j {|{"name":2}|};
            pt_s "raw";
            pt_j {|{"name":"c1","description":"second"}|};
          ]));
  pt_pairs "seed12"
    (command_state_of_json
       (pt_o [ ("key", pt_j {|{"name":"other"}|}); ("raw", pt_s "x") ]));
  pt_pairs "seed13" (command_state_of_json (pt_s "x"));
  pt_pairs "seed14" (command_state_of_json Json.Null);
  pt_pairs "seed15" (command_state_of_json (pt_n "1"));
  pt_pairs "seed16"
    (skill_state_of_json
       (pt_a
          [
            pt_j {|{"id":"s1"}|};
            pt_j {|{"content":"no id"}|};
            pt_j {|{"id":true}|};
            pt_j {|{"id":"s1","content":5}|};
          ]));
  pt_pairs "seed17"
    (skill_state_of_json
       (pt_o [ ("key", pt_j {|{"id":"other"}|}); ("raw", Json.Null) ]));
  pt_pairs "seed18" (skill_state_of_json (Json.Bool true));
  pt_pairs "seed19" (skill_state_of_json (pt_a []));
  pt_preco "seed20" (provider_record_of_json (pt_j {|{"models":[]}|}));
  pt_preco "seed21" (provider_record_of_json (pt_s "x"));
  pt_preco "seed22" (provider_record_of_json (pt_j {|{"provider":null}|}));
  pt_preco "seed23" (provider_record_of_json (pt_j {|{"provider":"p"}|}));
  pt_preco "seed24"
    (provider_record_of_json
       (pt_o
          [
            ("provider", pt_j {|{"id":"p"}|});
            ( "models",
              pt_a
                [
                  pt_o [ ("id", pt_s "m1"); ("v", pt_n "1"); ("v", pt_n "2") ];
                  pt_j {|{"name":"no id"}|};
                  pt_j {|{"id":"m1","v":9}|};
                ] );
          ]));
  pt_preco "seed25"
    (provider_record_of_json
       (pt_o
          [
            ("provider", pt_j {|{"id":"p"}|});
            ( "models",
              pt_o
                [
                  ( "key",
                    pt_o [ ("id", pt_s "other"); ("v", pt_n "1"); ("v", pt_n "2") ] );
                  ("raw", pt_s "x");
                ] );
          ]));
  pt_preco "seed26"
    (provider_record_of_json (pt_j {|{"provider":{"id":"p"},"models":"x"}|}));
  pt_preco "seed27"
    (provider_record_of_json (pt_j {|{"provider":{"id":"p"}}|}));
  pt_preco "seed28"
    (provider_record_of_json
       (pt_j {|{"provider":{"id":"p"},"sourceConnection":null}|}));
  List.iteri
    (fun i value ->
      pt_preco
        (Printf.sprintf "seed3%d" i)
        (provider_record_of_json
           (pt_o [ ("provider", pt_j {|{"id":"p"}|}); ("sourceConnection", value) ])))
    [ Json.Bool false; pt_n "0"; pt_s ""; pt_j {|{"kind":"oauth"}|}; pt_a [] ];
  pt_preco "seed35"
    (provider_record_of_json
       (pt_o
          [
            ("provider", pt_j {|{"id":"p"}|});
            ("sourceConnection", Json.Null);
            ("sourceConnection", pt_j {|{"kind":"oauth"}|});
          ]));
  pt_pprov "seed36"
    (provider_state_of_json
       (pt_a
          [
            pt_j {|{"provider":{"id":"p1"},"models":[]}|};
            pt_j {|{"models":[]}|};
            pt_j {|{"provider":{"name":"no id"}}|};
            pt_j {|{"provider":{"id":2}}|};
            pt_j {|{"provider":null}|};
            pt_s "raw";
            pt_j {|{"provider":{"id":"p1","v":2},"sourceConnection":"conn"}|};
          ]));
  pt_pprov "seed37"
    (provider_state_of_json
       (pt_o
          [
            ("key1", pt_j {|{"provider":{"id":"other"}}|});
            ("key2", pt_j {|{"provider":null}|});
            ("key3", pt_j {|{"models":[]}|});
            ("key4", pt_s "raw");
            ("key1", pt_j {|{"provider":{"id":"dup"}}|});
          ]));
  pt_pprov "seed38" (provider_state_of_json (pt_s "x"));
  pt_pprov "seed39" (provider_state_of_json Json.Null);
  let providers_arg : provider_state =
    [
      ( "argp",
        {
          provider = pt_j {|{"id":"argp"}|};
          models = [];
          source_connection = None;
        } );
    ]
  in
  pt_pmodel "seed40"
    (model_state_of_json providers_arg
       (pt_o
          [
            ( "models",
              pt_o
                [
                  ( "p1",
                    pt_a
                      [
                        pt_o [ ("id", pt_s "m1"); ("v", pt_n "1"); ("v", pt_n "2") ];
                        pt_j {|{"name":"no id"}|};
                        pt_j {|{"id":"m1","v":9}|};
                      ] );
                  ("p2", pt_o [ ("key", pt_j {|{"id":"other"}|}) ]);
                  ("p3", pt_s "raw");
                  ("p4", Json.Null);
                ] );
            ( "defaultModel",
              pt_j {|{"providerID":"p1","modelID":"m1"}|} );
            ("providers", pt_j {|{"ignored":{"provider":null}}|});
          ]));
  pt_pmodel "seed41"
    (model_state_of_json providers_arg
       (pt_j {|{"models":[{"id":"m1"}]}|}));
  pt_pmodel "seed42" (model_state_of_json providers_arg (pt_o []));
  pt_pmodel "seed43" (model_state_of_json providers_arg (pt_s "x"));
  let dm label value =
    pt_pdm label
      (model_state_of_json [] (pt_o [ ("defaultModel", value) ])).default_model
  in
  dm "seed44" (pt_j {|{"providerID":"p","modelID":"m"}|});
  dm "seed45" (pt_j {|{"providerID":"p"}|});
  dm "seed46" (pt_j {|{"modelID":"m"}|});
  dm "seed47" (pt_j {|{"providerID":1,"modelID":"m"}|});
  dm "seed48" (pt_j {|{"providerID":"p","modelID":null}|});
  dm "seed49" (pt_s "p/m");
  dm "seed50" Json.Null;
  dm "seed51" (pt_j {|{"providerID":"p","modelID":"m","x":1}|});
  pt_pdm "seed52" (model_state_of_json [] (pt_o [])).default_model;
  pt_pprov "seed53"
    (model_state_of_json providers_arg
       (pt_j {|{"providers":{"zzz":{"provider":null}}}|}))
      .providers;
  (* ---- editor_ref sync ---- *)
  let cell =
    ref { agents = [ ("a", pt_j {|{"id":"a"}|}) ]; default = None }
  in
  let editor = agent_editor_ref cell in
  editor.agent_update "b" (fun current -> current);
  pt_pagent "ref01" !cell;
  cell :=
    { agents = [ ("external", pt_j {|{"id":"external"}|}) ]; default = Some "external" };
  pt_pjl "ref02" (editor.agent_list ());
  pt_pjo "ref03" (editor.agent_get "external");
  editor.agent_default (Some "b");
  pt_pagent "ref04" !cell;
  pt_try "ref05" (fun () ->
      editor.agent_update "boom" (fun _ -> failwith "ref-agent-boom"));
  pt_pagent "ref06" !cell;
  pt_pjl "ref07" (editor.agent_list ());
  editor.agent_update "c" (fun current -> current);
  pt_pagent "ref08" !cell;
  editor.agent_remove "a";
  pt_pagent "ref09" !cell;
  let ccell = ref [ ("c1", pt_j {|{"name":"c1"}|}) ] in
  let ceditor = command_editor_ref ccell in
  ccell := [ ("external", pt_j {|{"name":"external"}|}) ];
  ceditor.command_add (pt_j {|{"description":"no name, no-op"}|});
  pt_pairs "ref10" !ccell;
  ceditor.command_add (pt_j {|{"name":"c2","description":"d"}|});
  pt_pairs "ref11" !ccell;
  let scell = ref [ ("s1", pt_j {|{"id":"s1","content":"b"}|}) ] in
  let seditor = skill_editor_ref scell in
  scell := [ ("external", pt_j {|{"id":"external"}|}) ];
  seditor.skill_update "absent" (fun current -> current);
  pt_pairs "ref12" !scell;
  pt_pjl "ref13" (seditor.skill_list ());
  pt_try "ref14" (fun () ->
      seditor.skill_update "s1" (fun _ -> failwith "ref-skill-boom"));
  pt_pairs "ref15" !scell;
  seditor.skill_add (pt_j {|{"id":"s2"}|});
  pt_pairs "ref16" !scell;
  seditor.skill_remove "s1";
  pt_pairs "ref17" !scell;
  let pcell : provider_state ref = ref [] in
  let peditor = provider_editor_ref pcell in
  pt_try "ref18" (fun () ->
      peditor.provider_update "boom" (fun _ -> failwith "ref-provider-boom"));
  pt_pprov "ref19" !pcell;
  pt_pjl "ref20" (List.map pt_record_json (peditor.provider_list ()));
  pt_preco "ref21" (peditor.provider_get "boom");
  peditor.provider_remove "missing";
  pt_pprov "ref22" !pcell;
  pt_try "ref23" (fun () ->
      peditor.provider_models_update "boom2" "m1" (fun _ ->
          failwith "ref-models-boom"));
  pt_pprov "ref24" !pcell;
  pt_preco "ref25" (peditor.provider_get "boom2");
  peditor.provider_models_set "boom2" [ pt_j {|{"id":"m9"}|} ];
  pt_pprov "ref26" !pcell;
  peditor.provider_add
    {
      provider = pt_j {|{"id":"p9"}|};
      models = [];
      source_connection = Some (pt_s "conn");
    };
  pt_pprov "ref27" !pcell;
  peditor.provider_models_remove "boom2" "m9";
  pt_pprov "ref28" !pcell;
  let mcell : model_state ref =
    ref
      {
        models = [ ("p1", [ ("m1", pt_j {|{"id":"m1"}|}) ]) ];
        default_model = None;
        providers = [];
      }
  in
  let meditor = model_editor_ref mcell in
  meditor.model_default_set "p1" "m1";
  pt_pmodel "ref29" !mcell;
  pt_try "ref30" (fun () ->
      meditor.model_update "p1" "m1" (fun _ -> failwith "ref-model-boom"));
  pt_pmodel "ref31" !mcell;
  pt_pjl "ref32" (meditor.model_list None);
  meditor.model_update "p1" "m2" (fun current -> current);
  pt_pmodel "ref33" !mcell;
  meditor.model_remove "p1" "m1";
  pt_pmodel "ref34" !mcell;
  pt_pdm "ref35" (meditor.model_default_get ());
  pt_pjl "ref36" (List.map pt_record_json (meditor.model_provider_list ()));
  (* ---- create_registry / registry reads / seed_json ---- *)
  let on_event_log = ref [] in
  let registry =
    create_registry ~seed:pt_full_seed
      ~on_event:(fun event -> on_event_log := !on_event_log @ [ event ])
      ()
  in
  pt_print_registry "cre01" registry;
  pt_pss "cre02" !on_event_log;
  pt_reg_seed "cre03" registry;
  let dispose_ref = ref (fun () -> ()) in
  pt_try "cre04" (fun () ->
      dispose_ref :=
        State.transform (registry : domain_registry).providers (fun editor ->
            editor.provider_add
              {
                provider = pt_j {|{"id":"p3"}|};
                models = [ ("m9", pt_j {|{"id":"m9"}|}) ];
                source_connection = None;
              };
            editor.provider_update "p1" (fun current ->
                set_field "name" (pt_s "P1-renamed") current)));
  pt_reg_providers "cre05" registry;
  pt_pprov "cre06" (registry_models registry).providers;
  pt_reg_seed "cre07" registry;
  pt_pss "cre08" (registry_events registry);
  pt_pss "cre09" !on_event_log;
  pt_try "cre10" (fun () -> !dispose_ref ());
  pt_print_registry "cre11" registry;
  pt_reg_seed "cre12" registry;
  pt_pss "cre13" !on_event_log;
  let registry = create_registry () in
  pt_print_registry "cre20" registry;
  pt_reg_seed "cre21" registry;
  let registry2 = create_registry ~seed:(pt_s "not-object") () in
  pt_print_registry "cre22" registry2;
  pt_reg_seed "cre23" registry2;
  let registry3 =
    create_registry
      ~seed:
        (pt_j
           {|{"agent":"x","command":1,"skill":null,"provider":[],"model":"y"}|})
      ()
  in
  pt_print_registry "cre24" registry3;
  pt_reg_seed "cre25" registry3;
  let registry4 =
    create_registry
      ~seed:
        (pt_j
           {|{"agent":{"agents":[{"id":"a1"}],"default":"a1"},"command":[{"name":"c1","extra":1}],"skill":[{"id":"s1"}],"provider":[{"provider":{"id":"p1"},"models":[{"id":"m1"}]}],"model":{"models":{"p1":[{"id":"m1"}]}}}|})
      ()
  in
  pt_print_registry "cre26" registry4;
  pt_reg_seed "cre27" registry4;
  let registry5 =
    create_registry
      ~seed:
        (pt_o
           [
             ("agent", pt_j {|{"agents":{"a":{"id":"a"}},"default":"a"}|});
             ("agent", pt_j {|{"agents":{},"default":"dup-ignored"}|});
           ])
      ()
  in
  pt_reg_agents "cre28" registry5;
  (* ---- apply_snapshot ---- *)
  let report_log = ref [] in
  let report_calls = ref 0 in
  let apply_logged registry snapshot =
    apply_snapshot registry
      ~report:(fun state cause ->
        incr report_calls;
        report_log := !report_log @ [ state ^ ":" ^ cause ])
      snapshot
  in
  let on_event_log = ref [] in
  let registry =
    create_registry ~seed:pt_full_seed
      ~on_event:(fun event -> on_event_log := !on_event_log @ [ event ])
      ()
  in
  let snapshot =
    pt_j
      {|{"agent":{"agents":{"plan":{"id":"plan","mode":"subagent","extra":1},"newagent":{"id":"newagent"}},"default":"newagent"},"command":{"c1":{"name":"c1","description":"new-desc","extra":"dropped"},"c2":{"name":"c2"}},"skill":{"s1":{"id":"s1"},"s2":{"id":"s2","content":"body"}},"provider":{"p1":{"provider":{"id":"p1","name":"replaced"},"models":{"m2":{"id":"m2"}},"sourceConnection":null},"p3":{"provider":{"id":"p3"},"models":[{"id":"m9"}]}},"model":{"models":{"p1":{"m1":{"id":"m1","x":1},"mnew":{"id":"mnew"}},"ghostp":{"gm":{"id":"gm"}}},"defaultModel":{"providerID":"p1","modelID":"mnew"}}}|}
  in
  let dispose_ref = ref (fun () -> ()) in
  pt_try "snap01" (fun () -> dispose_ref := apply_logged registry snapshot);
  pt_print_registry "snap02" registry;
  pt_pss "snap03" !on_event_log;
  pt_pss "snap04" !report_log;
  pi "snap05" !report_calls;
  pt_reg_seed "snap06" registry;
  pt_try "snap07" (fun () -> !dispose_ref ());
  pt_print_registry "snap08" registry;
  pt_pss "snap09" !on_event_log;
  pt_try "snap10" (fun () -> !dispose_ref ());
  pt_pss "snap11" (registry_events registry);
  pt_pss "snap12" !report_log;
  pi "snap13" !report_calls;
  pt_try "snap14" (fun () -> dispose_ref := apply_logged registry snapshot);
  pt_pss "snap15" (registry_events registry);
  pt_reg_agents "snap16" registry;
  pt_try "snap17" (fun () -> !dispose_ref ());
  pt_pss "snap18" (registry_events registry);
  (* identical snapshots / empty domains / default projection *)
  let seed =
    pt_j
      {|{"agent":{"agents":{"build":{"id":"build"}},"default":"build"},"command":{"c1":{"name":"c1"}},"skill":{"s1":{"id":"s1","content":"b"}},"provider":{"p1":{"provider":{"id":"p1"},"models":{}}},"model":{"models":{"p1":{"m1":{"id":"m1"}}},"defaultModel":{"providerID":"p1","modelID":"m1"}}}|}
  in
  let identical = seed in
  let registry = create_registry ~seed () in
  let d1 = ref (fun () -> ()) in
  let d2 = ref (fun () -> ()) in
  pt_try "snap20" (fun () -> d1 := apply_logged registry identical);
  pt_pss "snap21" (registry_events registry);
  pt_try "snap22" (fun () -> d2 := apply_logged registry identical);
  pt_pss "snap23" (registry_events registry);
  pt_try "snap24" (fun () -> !d2 ());
  pt_pss "snap25" (registry_events registry);
  pt_try "snap26" (fun () -> !d1 ());
  pt_pss "snap27" (registry_events registry);
  pt_pss "snap28" !report_log;
  let registry2 = create_registry ~seed () in
  pt_try "snap30" (fun () ->
      d1 :=
        apply_logged registry2
          (pt_j {|{"agent":{},"provider":{},"model":{}}|}));
  pt_pss "snap31" (registry_events registry2);
  pt_try "snap32" (fun () ->
      d2 :=
        apply_logged registry2
          (pt_j {|{"agent":{},"provider":{},"model":{}}|}));
  pt_pss "snap33" (registry_events registry2);
  pt_try "snap34" (fun () -> !d2 ());
  pt_try "snap35" (fun () -> !d1 ());
  pt_pss "snap36" (registry_events registry2);
  let registry3 = create_registry ~seed () in
  pt_try "snap40" (fun () ->
      d1 :=
        apply_logged registry3
          (pt_j {|{"agent":{"agents":{},"default":"ghost1"}}|}));
  pt_pss "snap41" (registry_events registry3);
  pt_reg_agents "snap42" registry3;
  pt_try "snap43" (fun () ->
      d2 :=
        apply_logged registry3
          (pt_j {|{"agent":{"agents":{},"default":"ghost2"}}|}));
  pt_pss "snap44" (registry_events registry3);
  pt_reg_agents "snap45" registry3;
  pt_try "snap46" (fun () -> !d2 ());
  pt_pss "snap47" (registry_events registry3);
  pt_reg_agents "snap48" registry3;
  pt_try "snap49" (fun () -> !d1 ());
  pt_pss "snap50" (registry_events registry3);
  pt_reg_agents "snap51" registry3;
  (* missing domains / non-object / wrong types / key mismatch *)
  let registry = create_registry ~seed:pt_full_seed () in
  pt_try "snap60" (fun () ->
      d1 :=
        apply_logged registry
          (pt_j {|{"agent":{"agents":{"x":{"id":"x"}}}}|}));
  pt_print_registry "snap61" registry;
  pt_try "snap62" (fun () -> !d1 ());
  pt_pss "snap63" (registry_events registry);
  List.iteri
    (fun i snapshot ->
      let registry = create_registry ~seed:pt_full_seed () in
      let d = ref (fun () -> ()) in
      pt_try (Printf.sprintf "snap7%d" (i * 3)) (fun () ->
          d := apply_logged registry snapshot);
      pt_pss (Printf.sprintf "snap7%d" ((i * 3) + 1)) (registry_events registry);
      pt_try (Printf.sprintf "snap7%d" ((i * 3) + 2)) (fun () -> !d ()))
    [ pt_s "x"; pt_a [ pt_j {|{"agent":{}}|} ]; Json.Null; pt_o [] ];
  let registry2 = create_registry ~seed:pt_full_seed () in
  let wrong =
    pt_j {|{"agent":"x","command":1,"skill":null,"provider":"y","model":[]}|}
  in
  pt_try "snap85" (fun () -> d1 := apply_logged registry2 wrong);
  pt_pss "snap86" (registry_events registry2);
  pt_print_registry "snap87" registry2;
  pt_try "snap88" (fun () -> d2 := apply_logged registry2 wrong);
  pt_pss "snap89" (registry_events registry2);
  pt_try "snap90" (fun () -> !d2 ());
  pt_pss "snap91" (registry_events registry2);
  pt_try "snap92" (fun () -> !d1 ());
  pt_pss "snap93" (registry_events registry2);
  let registry3 = create_registry ~seed:pt_full_seed () in
  pt_try "snap95" (fun () ->
      d1 :=
        apply_logged registry3
          (pt_j
             {|{"agent":{"agents":{"keyname":{"id":"value-id"}}},"command":{"wrongkey":{"name":"real-cmd","description":"d"}},"skill":{"wrongkey":{"id":"real-skill"}},"provider":{"wrongkey":{"provider":{"id":"real-provider"},"models":{}},"nullprov":{"provider":null,"models":{}}},"model":{"models":{"p1":{"rawmodel":"not-object"}}}}|}));
  pt_print_registry "snap96" registry3;
  pt_try "snap97" (fun () -> !d1 ());
  pt_pss "snap98" (registry_events registry3);
  let registry4 = create_registry ~seed:pt_full_seed () in
  pt_try "snap100" (fun () ->
      d1 :=
        apply_logged registry4
          (pt_j
             {|{"command":[{"name":"arr-cmd","extra":1}],"skill":[{"id":"arr-skill"}],"provider":[{"provider":{"id":"arr-provider"},"models":[{"id":"am"}]}]}|}));
  pt_print_registry "snap101" registry4;
  pt_try "snap102" (fun () -> !d1 ());
  pt_pss "snap103" (registry_events registry4);
  let registry5 = create_registry ~seed:pt_full_seed () in
  pt_try "snap105" (fun () ->
      d1 :=
        apply_logged registry5
          (pt_j
             {|{"agent":{"agents":[{"id":"arr-agent"},{"name":"no id filtered"}]},"model":{"models":{"p1":[{"id":"arr-model"},{"name":"no id filtered"}]}}}|}));
  pt_reg_agents "snap106" registry5;
  pt_reg_models "snap107" registry5;
  pt_pss "snap108" (registry_events registry5);
  pt_try "snap109" (fun () -> !d1 ());
  pt_pss "snap110" (registry_events registry5);
  pt_pss "snap111" !report_log;
  pi "snap112" !report_calls;
  (* on_event throws during apply_snapshot: event is
     appended before on_event runs *)
  let oe_log = ref [] in
  let registry6 =
    create_registry ~seed:pt_full_seed
      ~on_event:(fun event ->
        oe_log := !oe_log @ [ event ];
        failwith "on-event-boom")
      ()
  in
  let d6 = ref (fun () -> ()) in
  pt_try "snap120" (fun () -> d6 := apply_logged registry6 snapshot);
  pt_pss "snap121" (registry_events registry6);
  pt_pss "snap122" !oe_log;
  pt_pss "snap123" !report_log;
  pi "snap124" !report_calls;
  pt_try "snap125" (fun () -> !d6 ());
  pt_pss "snap126" (registry_events registry6);
  (* ---- State.transform per domain ---- *)
  let registry = create_registry ~seed:pt_full_seed () in
  let d_agent = ref (fun () -> ()) in
  let d_command = ref (fun () -> ()) in
  let d_skill = ref (fun () -> ()) in
  let d_provider = ref (fun () -> ()) in
  let d_model = ref (fun () -> ()) in
  pt_try "tr01" (fun () ->
      d_agent :=
        State.transform (registry : domain_registry).agents (fun editor ->
            editor.agent_update "via-transform" (fun current -> current);
            editor.agent_default (Some "via-transform")));
  pt_reg_agents "tr02" registry;
  pt_pss "tr03" (registry_events registry);
  pt_try "tr04" (fun () ->
      d_command :=
        State.transform (registry : domain_registry).commands (fun editor ->
            editor.command_add
              (pt_j {|{"name":"via-transform","extra":1}|})));
  pt_reg_commands "tr05" registry;
  pt_try "tr06" (fun () ->
      d_skill :=
        State.transform (registry : domain_registry).skills (fun editor ->
            editor.skill_add (pt_j {|{"id":"via-transform"}|})));
  pt_reg_skills "tr07" registry;
  pt_try "tr08" (fun () ->
      d_provider :=
        State.transform (registry : domain_registry).providers (fun editor ->
            editor.provider_models_update "new-provider" "m1"
              (fun current -> current)));
  pt_reg_providers "tr09" registry;
  pt_try "tr10" (fun () ->
      d_model :=
        State.transform (registry : domain_registry).models (fun editor ->
            editor.model_update "p1" "via-transform" (fun current -> current);
            editor.model_default_set "p1" "via-transform"));
  pt_reg_models "tr11" registry;
  pt_pss "tr12" (registry_events registry);
  pt_try "tr13" (fun () -> !d_agent ());
  pt_try "tr14" (fun () -> !d_command ());
  pt_try "tr15" (fun () -> !d_skill ());
  pt_try "tr16" (fun () -> !d_provider ());
  pt_try "tr17" (fun () -> !d_model ());
  pt_print_registry "tr18" registry;
  (* ungrouped throw: registration raises, reads re-raise *)
  let registry = create_registry ~seed:pt_full_seed () in
  let runs = ref 0 in
  let partial_calls = ref 0 in
  pt_try "tr20" (fun () ->
      let _dispose =
        State.transform (registry : domain_registry).agents (fun editor ->
            incr runs;
            editor.agent_update "partial" (fun current ->
                incr partial_calls;
                current);
            editor.agent_update "boom" (fun _ -> failwith "transform-boom"))
      in
      ());
  pi "tr21" !runs;
  pi "tr22" !partial_calls;
  pt_pss "tr23" (registry_events registry);
  pt_reg_agents "tr24" registry;
  pi "tr25" !runs;
  pt_reg_agents "tr26" registry;
  pi "tr27" !runs;
  pi "tr28" !partial_calls;
  pt_reg_commands "tr29" registry;
  pt_pss "tr30" (registry_events registry);
  pt_reg_seed "tr31" registry;
  let registry2 = create_registry ~seed:pt_full_seed () in
  let runs2 = ref 0 in
  pt_try "tr32" (fun () ->
      let _dispose =
        State.transform (registry2 : domain_registry).providers (fun editor ->
            incr runs2;
            editor.provider_update "boom-provider" (fun _ ->
                failwith "transform-provider-boom"))
      in
      ());
  pi "tr33" !runs2;
  pt_reg_providers "tr34" registry2;
  pi "tr35" !runs2;
  pt_pss "tr36" (registry_events registry2);
  pt_reg_models "tr37" registry2;
  (* on_event throws at transform registration *)
  let oe_log = ref [] in
  let registry3 =
    create_registry ~seed:pt_full_seed
      ~on_event:(fun event ->
        oe_log := !oe_log @ [ event ];
        failwith "on-event-boom")
      ()
  in
  let dispose_ref = ref (fun () -> ()) in
  pt_try "tr40" (fun () ->
      dispose_ref :=
        State.transform (registry3 : domain_registry).providers (fun editor ->
            editor.provider_update "p1" (fun current ->
                set_field "name" (pt_s "renamed") current)));
  pt_pss "tr41" (registry_events registry3);
  pt_pss "tr42" !oe_log;
  pt_reg_providers "tr43" registry3;
  pt_pss "tr44" (registry_events registry3);
  pt_try "tr45" (fun () -> !dispose_ref ());
  pt_pss "tr46" (registry_events registry3);
  pt_reg_providers "tr47" registry3;
  p "done" "plugin_transform"
