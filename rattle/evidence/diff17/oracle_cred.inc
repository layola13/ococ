  (* credential: scenario fragment, assumes hex/p/po/pj.
     Output lines prefixed cred_. *)
  let cred_key k = Credential.Key { key = k; metadata = None } in
  let cred_show_v label = function
    | Ok v -> Printf.printf "%s ok %s\n" label (hex (Credential.value_to_string v))
    | Error e -> Printf.printf "%s err %s\n" label (hex e)
  in
  let cred_show_e label = function
    | Ok e -> Printf.printf "%s ok %s\n" label (hex (Credential.entry_to_string e))
    | Error e -> Printf.printf "%s err %s\n" label (hex e)
  in
  let cred_values =
    [ "{}"; {|{"type":1}|}; {|{"type":"key","metadata":1}|};
      {|{"type":"bogus","metadata":1}|}; {|{"type":"bogus"}|};
      {|{"type":"key"}|}; {|{"type":"key","key":2}|};
      {|{"type":"oauth"}|}; {|{"type":"oauth","methodID":"m"}|};
      {|{"type":"oauth","methodID":"m","refresh":"r"}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a"}|};
      {|{"type":"external"}|}; "[]"; {|"x"|}; "null"; "42"; "true";
      {|{"type":"key","key":"k","configuration":1}|};
      {|{"type":"key","configuration":1}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":-1}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":1.5}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":"5"}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":9007199254740992}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":9007199254740991}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":1e3}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":-0}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":null}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":0,"metadata":{}}|};
      {|{"type":"key","type":"external","key":"k","methodID":"m"}|};
      {|{"type":"key","key":"k","metadata":{"a":1,"b":2},"configuration":{"b":3,"c":4}}|};
      {|{"type":"key","key":"k","configuration":{"b":3}}|};
      {|{"type":"key","key":"k","metadata":{},"configuration":{}}|};
      {|{"type":"key","key":"k","metadata":{"a":1},"configuration":{}}|};
      {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":5,"configuration":{"x":1}}|};
      {|{"type":"external","methodID":"m","configuration":1}|};
      {|{"type":"key","key":"k","zzz":9,"metadata":null}|};
      {|{"type":"external","methodID":"m","metadata":{"n":[1,true,null]},"extra":"y"}|};
      {|{"type":"KEY","key":"k"}|}; {|{"type":"","key":"k"}|};
      "{"; ""; {|{"type":"key","key":"k",}|} ]
  in
  List.iteri
    (fun i s ->
      cred_show_v (Printf.sprintf "cred_v%d" i) (Credential.value_of_string s))
    cred_values;
  let cred_public =
    [ {|{"type":"key","key":"k","metadata":{"a":1},"configuration":{"b":3}}|};
      {|{"type":"key","key":"k","configuration":1}|};
      {|{"type":"key","key":"k","configuration":{"b":3},"configuration":1}|};
      "[]"; {|{"type":"external","methodID":"m","configuration":{"x":1}}|} ]
  in
  List.iteri
    (fun i s ->
      cred_show_v
        (Printf.sprintf "cred_pub%d" i)
        (match Json.parse s with
         | Ok j -> Credential.value_of_json_public j
         | Error e -> Error (Json.error_to_string e)))
    cred_public;
  let cred_entries =
    [ "{}"; {|{"id":"i"}|}; {|{"id":"i","integrationID":"g"}|};
      {|{"id":"i","integrationID":"g","label":"l"}|};
      {|{"id":"i","integrationID":"g","label":"l","active":1}|};
      {|{"id":"i","integrationID":"g","label":"l","active":true}|};
      {|{"id":"i","integrationID":"g","label":"l","active":true,"value":{"type":"bogus"}}|};
      "[]"; {|{"id":1,"integrationID":"g","label":"l","active":true,"value":{}}|};
      {|{"id":"i","integrationID":"g","label":"l","active":false,"value":{"type":"key","key":"k","configuration":{"a":1}},"extra":2}|};
      {|{"id":"i","integrationID":"g","label":"l","active":true,"value":null}|};
      ""; "{" ]
  in
  List.iteri
    (fun i s ->
      cred_show_e (Printf.sprintf "cred_e%d" i) (Credential.entry_of_string s))
    cred_entries;
  (* direct Json construction: duplicate keys, first match *)
  let cred_dup =
    [ Json.Object
        [ ("type", Json.String "key"); ("type", Json.String "external");
          ("key", Json.String "k"); ("methodID", Json.String "m") ];
      Json.Object
        [ ("type", Json.String "key"); ("key", Json.String "k");
          ("metadata", Json.Object [ ("a", Json.Number "1") ]);
          ("metadata", Json.Number "9") ];
      Json.Object
        [ ("type", Json.String "key"); ("key", Json.String "k");
          ("configuration", Json.Object [ ("a", Json.Number "1") ]);
          ("configuration", Json.Number "9") ];
      Json.Object
        [ ("type", Json.String "key"); ("key", Json.String "k");
          ( "metadata",
            Json.Object
              [ ("a", Json.Number "1"); ("a", Json.Number "2");
                ("b", Json.Number "3") ] );
          ( "configuration",
            Json.Object [ ("a", Json.Number "9"); ("a", Json.Number "8") ] ) ];
      Json.Object
        [ ("type", Json.String "oauth"); ("methodID", Json.String "m");
          ("refresh", Json.String "r"); ("access", Json.String "a");
          ("expires", Json.Number "5"); ("expires", Json.Number "-1") ] ]
  in
  List.iteri
    (fun i j ->
      cred_show_v (Printf.sprintf "cred_dup%d" i) (Credential.value_of_json j))
    cred_dup;
  List.iteri
    (fun i j ->
      cred_show_v
        (Printf.sprintf "cred_duppub%d" i)
        (Credential.value_of_json_public j))
    cred_dup;
  (* encoding shapes *)
  let cred_enc_values =
    [ cred_key "k";
      Credential.Key { key = "k"; metadata = Some [] };
      Credential.Key
        { key = "k\"\\\n"; metadata = Some [ ("a", Json.Number "1.50") ] };
      Credential.OAuth
        { method_id = "m"; refresh = "r"; access = "a"; expires = 0;
          metadata = None };
      Credential.OAuth
        { method_id = "m"; refresh = "r"; access = "a"; expires = -5;
          metadata = Some [ ("x", Json.Bool true) ] };
      Credential.External { method_id = "m"; metadata = Some [] } ]
  in
  List.iteri
    (fun i v ->
      pj (Printf.sprintf "cred_enc%d" i) (Credential.value_to_json v);
      p (Printf.sprintf "cred_encs%d" i) (Credential.value_to_string v);
      p (Printf.sprintf "cred_method%d" i) (Credential.method_name v))
    cred_enc_values;
  let cred_entry0 : Credential.entry =
    { id = "c0"; integration_id = "g"; label = "L"; active = true;
      value = cred_key "k" }
  in
  pj "cred_entry_json" (Credential.entry_to_json cred_entry0);
  cred_show_e "cred_roundtrip"
    (Credential.entry_of_string (Credential.entry_to_string cred_entry0));
  let cred_info = Credential.info_of_entry cred_entry0 in
  Printf.printf "cred_info %s %s %s %s\n" (hex cred_info.info_id)
    (hex cred_info.info_integration_id) (hex cred_info.info_label)
    (hex (Credential.method_name cred_info.info_value));
  (* expiring boundaries *)
  let cred_oauth exp =
    Credential.OAuth
      { method_id = "m"; refresh = "r"; access = "a"; expires = exp;
        metadata = None }
  in
  List.iteri
    (fun i (exp, now, margin) ->
      Printf.printf "cred_exp%d %b\n" i
        (match margin with
         | None -> Credential.expiring ~now_ms:now (cred_oauth exp)
         | Some m -> Credential.expiring ~margin_ms:m ~now_ms:now (cred_oauth exp)))
    [ (0, 0, None); (0, 10000000, None); (1000, 1000, Some 0);
      (1001, 1000, Some 0); (301000, 1000, None); (301001, 1000, None);
      (1000, 2000, Some (-500)); (1500, 2000, Some (-500));
      (1501, 2000, Some (-500)); (1, 0, Some 0);
      (5, max_int - 10, Some 100); (5, max_int - 10, None);
      (-5, 0, Some 0) ];
  Printf.printf "cred_expkey %b cred_expext %b\n"
    (Credential.expiring ~now_ms:max_int (cred_key "k"))
    (Credential.expiring ~now_ms:max_int
       (Credential.External { method_id = "m"; metadata = None }));
  (* sorted direct: active asc, seq asc, id asc on tie *)
  let cred_row id active seq : Credential.stored =
    { entry =
        { id; integration_id = "g"; label = "l"; active; value = cred_key "k" };
      seq }
  in
  let cred_ids es =
    String.concat ","
      (List.map
         (fun (e : Credential.entry) -> e.id ^ if e.active then "*" else "")
         es)
  in
  p "cred_sorted"
    (cred_ids
       (List.map
          (fun (r : Credential.stored) -> r.entry)
          (Credential.sorted
             [ cred_row "b" true 0; cred_row "a" true 0; cred_row "z" false 5;
               cred_row "y" false 5; cred_row "q" false 1;
               cred_row "w" true 9 ])));
  (* store scenario *)
  let cred_st = Credential.create_store () in
  let cred_log = ref [] in
  Credential.subscribe_switched cred_st (fun ~integration_id cid ->
      cred_log :=
        (integration_id ^ ":" ^ (match cid with None -> "None" | Some c -> c))
        :: !cred_log);
  Credential.subscribe_switched cred_st (fun ~integration_id:_ _ ->
      failwith "boom");
  Credential.subscribe_switched cred_st (fun ~integration_id cid ->
      cred_log :=
        ("second:" ^ integration_id ^ ":"
        ^ (match cid with None -> "None" | Some c -> c))
        :: !cred_log);
  let cred_dump label =
    Printf.printf "%s all=%s log=%s\n" label
      (hex (cred_ids (Credential.all cred_st)))
      (hex (String.concat "," (List.rev !cred_log)));
    cred_log := []
  in
  let cred_c1 =
    Credential.create cred_st ~id:"c1" ~integration_id:"g1" (cred_key "k1")
  in
  Printf.printf "cred_c1 %s %s %b\n" (hex cred_c1.id) (hex cred_c1.label)
    cred_c1.active;
  cred_dump "cred_s1";
  let cred_c2 =
    Credential.create cred_st ~id:"c2" ~integration_id:"g1" ~activate:false
      (cred_key "k2")
  in
  Printf.printf "cred_c2_active %b\n" cred_c2.active;
  cred_dump "cred_s2";
  let cred_c3 =
    Credential.create cred_st ~id:"c3" ~integration_id:"g2" ~activate:false
      (cred_key "k3")
  in
  Printf.printf "cred_c3_active %b\n" cred_c3.active;
  cred_dump "cred_s3";
  let cred_c4 =
    Credential.create cred_st ~id:"c4" ~integration_id:"g1" ~activate:true
      ~label:"four" (cred_key "k4")
  in
  Printf.printf "cred_c4_active %b\n" cred_c4.active;
  cred_dump "cred_s4";
  Printf.printf "cred_list_g1 %s cred_active_g1 %s cred_active_zz %s cred_get_c2 %s cred_get_zz %s\n"
    (hex (cred_ids (Credential.list cred_st "g1")))
    (hex (match Credential.active_entry cred_st "g1" with Some e -> e.id | None -> "None"))
    (hex (match Credential.active_entry cred_st "zz" with Some e -> e.id | None -> "None"))
    (hex (match Credential.get cred_st "c2" with Some e -> e.id | None -> "None"))
    (hex (match Credential.get cred_st "zz" with Some e -> e.id | None -> "None"));
  (try
     ignore (Credential.create cred_st ~id:"c1" ~integration_id:"g9" (cred_key "kx"));
     print_endline "cred_dup_create ok"
   with Invalid_argument m -> Printf.printf "cred_dup_create err %s\n" (hex m));
  cred_dump "cred_sdup";
  Printf.printf "cred_act_c4 %b\n" (Credential.activate cred_st "c4");
  cred_dump "cred_s5";
  Printf.printf "cred_act_c1 %b\n" (Credential.activate cred_st "c1");
  cred_dump "cred_s6";
  Printf.printf "cred_act_zz %b\n" (Credential.activate cred_st "zz");
  cred_dump "cred_s7";
  Printf.printf "cred_upd %b %b %b %b\n"
    (Credential.update cred_st "c2" ~label:"L2" ())
    (Credential.update cred_st "zz" ~label:"x" ())
    (Credential.update cred_st "c2" ())
    (Credential.update cred_st "c2" ~value:(cred_oauth 7) ());
  Printf.printf "cred_c2_after %s\n"
    (hex
       (match Credential.get cred_st "c2" with
        | Some e -> Credential.entry_to_string e
        | None -> "None"));
  cred_dump "cred_s8";
  Printf.printf "cred_ul %s %s %s\n"
    (hex (Credential.unique_label cred_st ~integration_id:"g1" "default"))
    (hex (Credential.unique_label cred_st ~integration_id:"g1" "L2"))
    (hex (Credential.unique_label cred_st ~integration_id:"g9" "default"));
  ignore
    (Credential.create cred_st ~id:"c5" ~integration_id:"g1"
       ~label:"default 2" ~activate:false (cred_key "k5"));
  Printf.printf "cred_ul2 %s\n"
    (hex (Credential.unique_label cred_st ~integration_id:"g1" "default"));
  cred_dump "cred_s9";
  Printf.printf "cred_rm_c5 %b\n" (Credential.remove cred_st "c5");
  cred_dump "cred_s10";
  Printf.printf "cred_rm_c1 %b\n" (Credential.remove cred_st "c1");
  cred_dump "cred_s11";
  Printf.printf "cred_rm_zz %b\n" (Credential.remove cred_st "zz");
  cred_dump "cred_s12";
  Credential.set_active cred_st "g1" "nope";
  cred_dump "cred_s13";
  Printf.printf "cred_active_after_setunknown %s list=%s\n"
    (hex (match Credential.active_entry cred_st "g1" with Some e -> e.id | None -> "None"))
    (hex (cred_ids (Credential.list cred_st "g1")));
  (* activate the newest-but-unflagged selection: no-op *)
  Printf.printf "cred_act_unflagged %b\n" (Credential.activate cred_st "c4");
  cred_dump "cred_s14";
  Printf.printf "cred_rm_unflagged %b\n" (Credential.remove cred_st "c4");
  cred_dump "cred_s15";
  List.iter
    (fun (e : Credential.entry) ->
      if e.integration_id = "g1" then ignore (Credential.remove cred_st e.id))
    (Credential.all cred_st);
  cred_dump "cred_s16";
  Credential.publish_switched cred_st ~integration_id:"gx" None;
  cred_dump "cred_s17_publish";
  (* unique_label gap: default + default 3 taken -> default 2 *)
  let cred_stu = Credential.create_store () in
  ignore (Credential.create cred_stu ~id:"u1" ~integration_id:"g" ~label:"default" (cred_key "k"));
  ignore
    (Credential.create cred_stu ~id:"u2" ~integration_id:"g"
       ~label:"default 3" ~activate:false (cred_key "k"));
  ignore
    (Credential.create cred_stu ~id:"u3" ~integration_id:"h"
       ~label:"default 2" (cred_key "k"));
  p "cred_ul_gap" (Credential.unique_label cred_stu ~integration_id:"g" "default");
  (* connection order / getenv short-circuit *)
  let cred_st2 = Credential.create_store () in
  ignore (Credential.create cred_st2 ~id:"a1" ~integration_id:"own" (cred_key "k"));
  ignore
    (Credential.create cred_st2 ~id:"a2" ~integration_id:"own"
       ~activate:false (cred_key "k"));
  ignore (Credential.create cred_st2 ~id:"b1" ~integration_id:"shared" (cred_key "k"));
  ignore
    (Credential.create cred_st2 ~id:"b2" ~integration_id:"shared"
       ~activate:false (cred_key "k"));
  let cred_calls = ref [] in
  let cred_getenv name =
    cred_calls := name :: !cred_calls;
    match name with "E1" -> Some "" | "E2" -> Some "v" | _ -> None
  in
  let cred_conn label store ?shared ?env ?identity () =
    cred_calls := [];
    let r =
      Credential.connection_credential_id store ~integration_id:"own"
        ?shared_integration_ids:shared ?env_names:env ~getenv:cred_getenv
        ?identity_named:identity ()
    in
    Printf.printf "%s %s calls=%s\n" label
      (hex (match r with Some s -> s | None -> "None"))
      (hex (String.concat "," (List.rev !cred_calls)))
  in
  cred_conn "cred_conn_shared" cred_st2 ~shared:[ "shared" ] ~env:[ "E1"; "E2" ] ();
  cred_conn "cred_conn_own" cred_st2 ~env:[ "E1"; "E2" ] ();
  cred_conn "cred_conn_identity" cred_st2 ~shared:[ "shared" ] ~env:[ "E2" ]
    ~identity:true ();
  cred_conn "cred_conn_shared_empty" cred_st2 ~shared:[ "empty"; "shared" ] ();
  cred_conn "cred_conn_shared_two" cred_st2 ~shared:[ "shared"; "own" ] ();
  let cred_st3 = Credential.create_store () in
  cred_conn "cred_conn_env" cred_st3 ~env:[ "E1"; "E2"; "E3" ] ();
  cred_conn "cred_conn_env_first" cred_st3 ~env:[ "E2"; "E1" ] ();
  cred_conn "cred_conn_none" cred_st3 ();
  Printf.printf "cred_conn_entry %s %s %s %s\n"
    (hex (match Credential.connection_entry cred_st2 ~integration_id:"own" ~shared_integration_ids:[ "shared" ] () with Some e -> e.id | None -> "None"))
    (hex (match Credential.connection_entry cred_st2 ~integration_id:"own" () with Some e -> e.id | None -> "None"))
    (hex (match Credential.connection_entry cred_st2 ~integration_id:"own" ~shared_integration_ids:[ "empty"; "shared" ] () with Some e -> e.id | None -> "None"))
    (hex (match Credential.connection_entry cred_st3 ~integration_id:"own" () with Some e -> e.id | None -> "None"));
  p "cred_st2_all" (cred_ids (Credential.all cred_st2));
  (* auto id shape only: clock/random host-side *)
  let cred_auto = Credential.create cred_st3 ~integration_id:"g" (cred_key "k") in
  Printf.printf "cred_auto len=%d prefix=%s active=%b label=%s\n"
    (String.length cred_auto.id) (hex (String.sub cred_auto.id 0 5))
    cred_auto.active (hex cred_auto.label);
  let cred_gen = Credential.create_id () in
  Printf.printf "cred_create_id len=%d prefix=%s\n" (String.length cred_gen)
    (hex (String.sub cred_gen 0 5));
