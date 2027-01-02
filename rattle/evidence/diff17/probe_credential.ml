(* Probe: pin Credential semantics before porting. *)
let show_r label = function
  | Ok v -> Printf.printf "%s Ok %s\n" label (Credential.value_to_string v)
  | Error e -> Printf.printf "%s Err %s\n" label e
let show_e label = function
  | Ok e -> Printf.printf "%s Ok %s\n" label (Credential.entry_to_string e)
  | Error e -> Printf.printf "%s Err %s\n" label e
let v s = Credential.value_of_string s
let vp s =
  match Json.parse s with
  | Ok j -> Credential.value_of_json_public j
  | Error e -> Error (Json.error_to_string e)
let key k = Credential.Key { key = k; metadata = None }
let ids es = String.concat "," (List.map (fun (e:Credential.entry) -> e.id ^ (if e.active then "*" else "")) es)
let () =
  (* codec error order: type, metadata, then variant fields *)
  show_r "e01" (v {|{}|});
  show_r "e02" (v {|{"type":1}|});
  show_r "e03" (v {|{"type":"key","metadata":1}|});
  show_r "e04" (v {|{"type":"bogus","metadata":1}|});
  show_r "e05" (v {|{"type":"bogus"}|});
  show_r "e06" (v {|{"type":"key"}|});
  show_r "e07" (v {|{"type":"key","key":2}|});
  show_r "e08" (v {|{"type":"oauth"}|});
  show_r "e09" (v {|{"type":"oauth","methodID":"m"}|});
  show_r "e10" (v {|{"type":"oauth","methodID":"m","refresh":"r"}|});
  show_r "e11" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a"}|});
  show_r "e12" (v {|{"type":"external"}|});
  show_r "e13" (v {|[]|}); show_r "e14" (v {|"x"|}); show_r "e15" (v {|null|});
  show_r "e16" (v {|{"type":"key","key":"k","configuration":1}|});
  show_r "e17" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":-1}|});
  show_r "e18" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":1.5}|});
  show_r "e19" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":"5"}|});
  show_r "e20" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":9007199254740992}|});
  show_r "e21" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":9007199254740991}|});
  show_r "e22" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":1e3}|});
  show_r "e23" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":-0}|});
  show_r "e24" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":null}|});
  (* duplicate keys: Json.parse dedup? first or last *)
  show_r "dup1" (v {|{"type":"key","type":"external","key":"k","methodID":"m"}|});
  (* configuration merge order *)
  show_r "cfg1" (v {|{"type":"key","key":"k","metadata":{"a":1,"b":2},"configuration":{"b":3,"c":4}}|});
  show_r "cfg2" (v {|{"type":"key","key":"k","configuration":{"b":3}}|});
  show_r "cfg3" (v {|{"type":"key","key":"k","metadata":{},"configuration":{}}|});
  show_r "cfg4" (v {|{"type":"oauth","methodID":"m","refresh":"r","access":"a","expires":5,"configuration":{"x":1}}|});
  show_r "cfg5" (vp {|{"type":"key","key":"k","metadata":{"a":1},"configuration":{"b":3}}|});
  show_r "cfg6" (vp {|{"type":"key","key":"k","configuration":1}|});
  show_r "cfg7" (vp {|[]|});
  (* extra fields ignored, metadata null *)
  show_r "x1" (v {|{"type":"key","key":"k","zzz":9,"metadata":null}|});
  show_r "x2" (v {|{"type":"external","methodID":"m","metadata":{"n":[1,true,null]}}|});
  (* entry codec order *)
  show_e "en1" (Credential.entry_of_string {|{}|});
  show_e "en2" (Credential.entry_of_string {|{"id":"i"}|});
  show_e "en3" (Credential.entry_of_string {|{"id":"i","integrationID":"g"}|});
  show_e "en4" (Credential.entry_of_string {|{"id":"i","integrationID":"g","label":"l"}|});
  show_e "en5" (Credential.entry_of_string {|{"id":"i","integrationID":"g","label":"l","active":1}|});
  show_e "en6" (Credential.entry_of_string {|{"id":"i","integrationID":"g","label":"l","active":true}|});
  show_e "en7" (Credential.entry_of_string {|{"id":"i","integrationID":"g","label":"l","active":true,"value":{"type":"bogus"}}|});
  show_e "en8" (Credential.entry_of_string {|[]|});
  show_e "en9" (Credential.entry_of_string {|{"id":1,"integrationID":"g","label":"l","active":true,"value":{}}|});
  (* parse errors *)
  show_r "pe1" (v "{"); show_e "pe2" (Credential.entry_of_string "");
  (* expiring *)
  let oauth exp = Credential.OAuth { method_id="m"; refresh="r"; access="a"; expires=exp; metadata=None } in
  List.iter (fun (exp,now,margin) ->
    Printf.printf "exp %d %d %s %b\n" exp now
      (match margin with None->"-"|Some m->string_of_int m)
      (match margin with None -> Credential.expiring ~now_ms:now (oauth exp)
       | Some m -> Credential.expiring ~margin_ms:m ~now_ms:now (oauth exp)))
    [(0,0,None);(0,10_000_000,None);(1000,1000,Some 0);(1001,1000,Some 0);
     (301000,1000,None);(301001,1000,None);(1000,2000,Some (-500));
     (1500,2000,Some (-500));(1,0,Some 0);(5,max_int-10,Some 100)];
  Printf.printf "expkey %b expext %b\n"
    (Credential.expiring ~now_ms:max_int (key "k"))
    (Credential.expiring ~now_ms:max_int (Credential.External {method_id="m";metadata=None}));
  (* store *)
  let st = Credential.create_store () in
  let log = ref [] in
  Credential.subscribe_switched st (fun ~integration_id cid ->
    log := (integration_id ^ ":" ^ (match cid with None->"None"|Some c->c)) :: !log);
  Credential.subscribe_switched st (fun ~integration_id:_ _ -> failwith "boom");
  Credential.subscribe_switched st (fun ~integration_id cid ->
    log := ("second:" ^ integration_id ^ ":" ^ (match cid with None->"None"|Some c->c)) :: !log);
  let dump label =
    Printf.printf "%s all=[%s] log=[%s]\n" label (ids (Credential.all st))
      (String.concat "," (List.rev !log)); log := [] in
  let c1 = Credential.create st ~id:"c1" ~integration_id:"g1" (key "k1") in
  Printf.printf "c1 %s %s %b\n" c1.id c1.label c1.active; dump "s1";
  let c2 = Credential.create st ~id:"c2" ~integration_id:"g1" ~activate:false (key "k2") in
  Printf.printf "c2 active=%b\n" c2.active; dump "s2";
  let c3 = Credential.create st ~id:"c3" ~integration_id:"g2" ~activate:false (key "k3") in
  Printf.printf "c3 active=%b (first, activate=false)\n" c3.active; dump "s3";
  let c4 = Credential.create st ~id:"c4" ~integration_id:"g1" ~activate:true (key "k4") in
  Printf.printf "c4 active=%b\n" c4.active; dump "s4";
  Printf.printf "list_g1=[%s] active_g1=%s active_none=%s get_c2=%s get_zz=%s\n"
    (ids (Credential.list st "g1"))
    (match Credential.active_entry st "g1" with Some e->e.id|None->"None")
    (match Credential.active_entry st "zz" with Some e->e.id|None->"None")
    (match Credential.get st "c2" with Some e->e.id|None->"None")
    (match Credential.get st "zz" with Some e->e.id|None->"None");
  (* duplicate id *)
  (try ignore (Credential.create st ~id:"c1" ~integration_id:"g9" (key "kx"));
       print_endline "dup no-raise"
   with Invalid_argument m -> Printf.printf "dup Invalid_argument %s\n" m);
  dump "s_dup";
  (* activate already-active: no publish; activate other; activate missing *)
  Printf.printf "act_c4 %b\n" (Credential.activate st "c4"); dump "s5";
  Printf.printf "act_c1 %b\n" (Credential.activate st "c1"); dump "s6";
  Printf.printf "act_zz %b\n" (Credential.activate st "zz"); dump "s7";
  (* update *)
  Printf.printf "upd_c2 %b upd_zz %b upd_none %b\n"
    (Credential.update st "c2" ~label:"L2" ())
    (Credential.update st "zz" ~label:"x" ())
    (Credential.update st "c2" ());
  Printf.printf "c2label %s\n" (match Credential.get st "c2" with Some e->e.label|None->"None");
  dump "s8";
  (* unique_label *)
  Printf.printf "ul1 %s ul2 %s ul3 %s\n"
    (Credential.unique_label st ~integration_id:"g1" "default")
    (Credential.unique_label st ~integration_id:"g1" "L2")
    (Credential.unique_label st ~integration_id:"g9" "default");
  ignore (Credential.create st ~id:"c5" ~integration_id:"g1" ~label:"default 2" ~activate:false (key "k5"));
  Printf.printf "ul4 %s\n" (Credential.unique_label st ~integration_id:"g1" "default");
  dump "s9";
  (* remove non-active, then active (replacement newest), then last *)
  Printf.printf "rm_c5 %b\n" (Credential.remove st "c5"); dump "s10";
  Printf.printf "rm_c1(active) %b\n" (Credential.remove st "c1"); dump "s11";
  Printf.printf "active_g1=%s\n" (match Credential.active_entry st "g1" with Some e->e.id|None->"None");
  Printf.printf "rm_zz %b\n" (Credential.remove st "zz"); dump "s12";
  (* remove active when no entry flagged active? deactivate via set_active to unknown *)
  Credential.set_active st "g1" "nope"; dump "s13_setactive_unknown";
  Printf.printf "active_g1_after_setunknown=%s list=[%s]\n"
    (match Credential.active_entry st "g1" with Some e->e.id|None->"None")
    (ids (Credential.list st "g1"));
  (* active_entry picks newest inactive; removing it publishes? *)
  let newest = match Credential.active_entry st "g1" with Some e->e.id|None->"?" in
  Printf.printf "rm_newest_inactive %s %b\n" newest (Credential.remove st newest); dump "s14";
  (* drain g1 *)
  List.iter (fun (e:Credential.entry) ->
    if e.integration_id="g1" then ignore (Credential.remove st e.id))
    (Credential.all st);
  dump "s15_drained_g1";
  (* connection order / getenv short-circuit *)
  let st2 = Credential.create_store () in
  ignore (Credential.create st2 ~id:"a1" ~integration_id:"own" (key "k"));
  ignore (Credential.create st2 ~id:"a2" ~integration_id:"own" ~activate:false (key "k"));
  ignore (Credential.create st2 ~id:"b1" ~integration_id:"shared" (key "k"));
  ignore (Credential.create st2 ~id:"b2" ~integration_id:"shared" ~activate:false (key "k"));
  let calls = ref [] in
  let getenv name = calls := name :: !calls;
    match name with "E1" -> Some "" | "E2" -> Some "v" | _ -> None in
  let conn label ?shared ?env ?identity () =
    calls := [];
    let r = Credential.connection_credential_id st2 ~integration_id:"own"
      ?shared_integration_ids:shared ?env_names:env ~getenv
      ?identity_named:identity () in
    Printf.printf "%s %s getenv_calls=[%s]\n" label
      (match r with Some s->s|None->"None")
      (String.concat "," (List.rev !calls)) in
  conn "conn_shared" ~shared:["shared"] ~env:["E1";"E2"] ();
  conn "conn_own" ~env:["E1";"E2"] ();
  conn "conn_identity" ~shared:["shared"] ~env:["E2"] ~identity:true ();
  conn "conn_shared_empty_first" ~shared:["empty";"shared"] ();
  let st3 = Credential.create_store () in
  calls := [];
  let r = Credential.connection_credential_id st3 ~integration_id:"own"
    ~env_names:["E1";"E2";"E3"] ~getenv () in
  Printf.printf "conn_env_only %s calls=[%s]\n" (match r with Some s->s|None->"None")
    (String.concat "," (List.rev !calls));
  calls := [];
  let r = Credential.connection_credential_id st3 ~integration_id:"own"
    ~env_names:["E2";"E1"] ~getenv () in
  Printf.printf "conn_env_first_present %s calls=[%s]\n" (match r with Some s->s|None->"None")
    (String.concat "," (List.rev !calls));
  Printf.printf "conn_entry_shared %s conn_entry_own %s conn_entry_none %s\n"
    (match Credential.connection_entry st2 ~integration_id:"own" ~shared_integration_ids:["shared"] () with Some e->e.id|None->"None")
    (match Credential.connection_entry st2 ~integration_id:"own" () with Some e->e.id|None->"None")
    (match Credential.connection_entry st3 ~integration_id:"own" () with Some e->e.id|None->"None");
  (* sorted tie: same seq impossible via create; sorted is internal.
     all order: inactive first by seq, then active *)
  Printf.printf "st2_all=[%s]\n" (ids (Credential.all st2));
  (* create without id: shape only *)
  let auto = Credential.create st3 ~integration_id:"g" (key "k") in
  Printf.printf "auto_id_len %d prefix %s active %b\n" (String.length auto.id)
    (String.sub auto.id 0 5) auto.active;
  (* info_of_entry / method_name *)
  let inf = Credential.info_of_entry auto in
  Printf.printf "info %s %s %s %s\n" inf.info_id inf.info_integration_id inf.info_label
    (Credential.method_name inf.info_value)
