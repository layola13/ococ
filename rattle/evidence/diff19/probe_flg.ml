(* Probe, slice 19: flag_service + server_seed flags subset.
   Head (hex/p/po/pj) + oracle_flg.inc fragment + flg_run (),
   mirroring the diff19 driver shape. Oracle substitutes in
   this directory: config.ml, config_load.ml, server_seed.ml,
   flag_service.ml (extracts noted in each file). *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)
let po label = function
  | None -> Printf.printf "%s None\n" label
  | Some s -> p label s
let pj label j = p label (Json.to_string j)

(* flag_service + server_seed flags subset: scenario fragment,
   assumes hex/p/po/pj. Output lines prefixed flg_, mirroring
   rattle_flg.inc. Same table as probe_flg.ml flg_run. Oracle
   substitutes: config.ml (Config.t extra subset), config_load.ml
   (entry verbatim), server_seed.ml (flags segment verbatim),
   flag_service.ml (whole module verbatim). *)
let flg_run () =
  let module SS = Server_seed in
  let module FS = Flag_service in
  let pi label n = Printf.printf "%s %d\n" label n in
  let pb label b = Printf.printf "%s %b\n" label b in
  let pl label xs =
    pi (label ^ ".n") (List.length xs);
    List.iteri (fun i s -> p (label ^ "." ^ string_of_int i) s) xs
  in
  let pst label states =
    pi (label ^ ".n") (List.length states);
    p label
      (String.concat ","
         (List.map
            (fun (key, state) ->
              key ^ "=" ^ (if state.SS.enabled then "1" else "0") ^ ":"
              ^ state.SS.source)
            states))
  in
  let fb key value = (key, Json.Bool value) in
  let mk_info extra : Config.t = { Config.empty with extra } in
  let doc_exp experimental =
    Config_load.Document
      { path = None; info = mk_info [ ("experimental", experimental) ] }
  in
  let doc fields = doc_exp (Json.Object fields) in
  let doc_none =
    Config_load.Document { path = None; info = mk_info [] }
  in
  let doc_extra extra =
    Config_load.Document { path = None; info = mk_info extra }
  in
  let integ fields =
    Config_load.Integration
      {
        integration_id = "i";
        organization = None;
        info = mk_info [ ("experimental", Json.Object fields) ];
      }
  in
  let well fields =
    Config_load.Wellknown
      {
        integration_id = "w";
        info = mk_info [ ("experimental", Json.Object fields) ];
      }
  in
  let dir = Config_load.Directory "/d" in
  let getenv_of env name = if name = "OPENCODE_FLAGS" then env else None in
  let res label channel env entries =
    pst label (SS.resolve_flags ~getenv:(getenv_of env) ~channel entries)
  in
  (* --- tables --- *)
  pl "flg_registry" SS.flag_registry;
  pl "flg_ui" SS.flag_ui;
  pl "flg_opt_in_only" SS.flag_opt_in_only;
  pl "flg_local_only" SS.flag_local_only;
  (* --- resolve_flags: channel / default --- *)
  res "flg_res_local" "local" None [];
  res "flg_res_dev" "dev" None [];
  res "flg_res_prod" "prod" None [];
  res "flg_res_empty_channel" "" None [];
  res "flg_res_Local" "Local" None [];
  res "flg_res_local_space" "local " None [];
  res "flg_res_local_dir_only" "local" None [ dir ];
  (* --- resolve_flags: OPENCODE_FLAGS --- *)
  res "flg_res_env_empty" "prod" (Some "") [];
  res "flg_res_env_all" "prod" (Some "all") [];
  res "flg_res_env_minus_all" "local" (Some "-all") [];
  res "flg_res_env_all_minus" "prod" (Some "all,-todo,-artifacts") [];
  res "flg_res_env_explicit" "prod" (Some "todo,artifacts,opencode_api") [];
  res "flg_res_env_minus_local" "local" (Some "-artifacts,-todo") [];
  res "flg_res_env_repeat_off" "prod" (Some "artifacts,-artifacts") [];
  res "flg_res_env_repeat_on" "prod" (Some "-artifacts,artifacts") [];
  res "flg_res_env_all_repeat_off" "prod" (Some "all,-all") [];
  res "flg_res_env_all_repeat_on" "prod" (Some " -all , all ") [];
  res "flg_res_env_whitespace" "prod"
    (Some " \t artifacts \r\n , \x0b\x0c todo \x0b ,,-machines\x0c") [];
  res "flg_res_env_empty_items" "prod" (Some ",, ,artifacts,,") [];
  res "flg_res_env_dash_forms" "prod"
    (Some "-,--artifacts,- artifacts,artifacts") [];
  res "flg_res_env_case_unknown" "prod"
    (Some "Artifacts,ARTIFACTS,unknown") [];
  res "flg_res_env_all_plus_optin" "prod" (Some "all,todo") [];
  res "flg_res_env_all_local" "local" (Some "all") [];
  res "flg_res_env_only_spaces" "local" (Some " \x0b\x0c\t ") [];
  (* --- resolve_flags: experimental config --- *)
  res "flg_res_cfg_all_flags" "prod" None [ doc [ fb "all_flags" true ] ];
  res "flg_res_cfg_all_flags_false_local" "local" None
    [ doc [ fb "all_flags" false ] ];
  res "flg_res_cfg_single" "prod" None
    [ doc [ fb "artifacts" true; fb "todo" true; fb "opencode_api" true ] ];
  res "flg_res_cfg_single_false_local" "local" None
    [ doc [ fb "artifacts" false ] ];
  res "flg_res_cfg_last_wins_a" "prod" None
    [ doc [ fb "artifacts" true ]; doc [ fb "todo" true ] ];
  res "flg_res_cfg_last_wins_b" "prod" None
    [ doc [ fb "todo" true ]; doc [ fb "artifacts" true ] ];
  res "flg_res_cfg_noexp_keeps" "prod" None
    [ doc [ fb "artifacts" true ]; doc_none; dir ];
  res "flg_res_cfg_empty_clears" "prod" None
    [ doc [ fb "artifacts" true ]; doc [] ];
  res "flg_res_cfg_nonobj_bool_clears" "prod" None
    [ doc [ fb "artifacts" true ]; doc_exp (Json.Bool true) ];
  res "flg_res_cfg_nonobj_string_clears" "prod" None
    [ doc [ fb "artifacts" true ]; doc_exp (Json.String "x") ];
  res "flg_res_cfg_nonobj_array_clears" "prod" None
    [ doc [ fb "artifacts" true ]; doc_exp (Json.Array [ Json.Bool true ]) ];
  res "flg_res_cfg_nonobj_null_clears" "prod" None
    [ doc [ fb "artifacts" true ]; doc_exp Json.Null ];
  res "flg_res_cfg_nonobj_number_clears" "prod" None
    [ doc [ fb "artifacts" true ]; doc_exp (Json.Number "1") ];
  res "flg_res_cfg_all_flags_fold" "prod" None
    [ doc [ fb "all_flags" true ]; doc [ fb "artifacts" false ] ];
  res "flg_res_cfg_all_flags_later_false" "prod" None
    [ doc [ fb "all_flags" true ]; doc [ fb "all_flags" false ] ];
  res "flg_res_cfg_all_flags_nonbool_later" "prod" None
    [
      doc [ fb "all_flags" true ];
      doc [ ("all_flags", Json.String "yes") ];
    ];
  res "flg_res_cfg_all_flags_nonbool_alone" "prod" None
    [ doc [ ("all_flags", Json.Number "1") ] ];
  res "flg_res_cfg_all_flags_nonobj_later" "prod" None
    [ doc [ fb "all_flags" true ]; doc_exp (Json.Bool false) ];
  res "flg_res_cfg_dup_key_first_false" "prod" None
    [ doc [ fb "artifacts" false; fb "artifacts" true ] ];
  res "flg_res_cfg_dup_key_first_true" "prod" None
    [ doc [ fb "artifacts" true; fb "artifacts" false ] ];
  res "flg_res_cfg_dup_all_flags_first" "prod" None
    [ doc [ fb "all_flags" false; fb "all_flags" true ] ];
  res "flg_res_cfg_dup_experimental_first" "prod" None
    [
      doc_extra
        [
          ("experimental", Json.Object [ fb "artifacts" true ]);
          ("experimental", Json.Object [ fb "todo" true ]);
        ];
    ];
  res "flg_res_cfg_dup_experimental_rev" "prod" None
    [
      doc_extra
        [
          ("experimental", Json.Object [ fb "todo" true ]);
          ("experimental", Json.Object [ fb "artifacts" true ]);
        ];
    ];
  res "flg_res_cfg_entry_kinds" "prod" None
    [ integ [ fb "artifacts" true ]; dir; well [ fb "todo" true ] ];
  res "flg_res_cfg_integ_clears_well" "prod" None
    [ well [ fb "artifacts" true ]; integ [] ];
  res "flg_res_cfg_nonbool_values" "prod" None
    [
      doc
        [
          ("artifacts", Json.String "true");
          ("todo", Json.Number "1");
          ("machines", Json.Null);
        ];
    ];
  res "flg_res_cfg_nonbool_false_local" "local" None
    [ doc [ ("artifacts", Json.String "false") ] ];
  res "flg_res_cfg_all_flags_optin" "prod" None
    [
      doc
        [ fb "all_flags" true; fb "todo" true; fb "env_secrets" false ];
    ];
  (* --- resolve_flags: precedence env > config > default --- *)
  res "flg_res_env_beats_cfg_off" "prod" (Some "-artifacts")
    [ doc [ fb "artifacts" true ] ];
  res "flg_res_env_beats_cfg_on" "prod" (Some "artifacts")
    [ doc [ fb "artifacts" false ] ];
  res "flg_res_env_all_beats_cfg_false" "prod" (Some "all")
    [ doc [ fb "artifacts" false ] ];
  res "flg_res_minus_all_cfg_all_flags" "prod" (Some "-all")
    [ doc [ fb "all_flags" true ] ];
  res "flg_res_env_all_cfg_optin_false" "prod" (Some "all")
    [ doc [ fb "todo" false; fb "artifacts" false ] ];
  (* --- resolve_flags: local_only --- *)
  res "flg_res_local_only_forced" "prod" (Some "all,opencode_api")
    [ doc [ fb "all_flags" true; fb "opencode_api" true ] ];
  res "flg_res_local_only_env_off_local" "local" (Some "-opencode_api") [];
  res "flg_res_local_only_cfg_off_dev" "dev" None
    [ doc [ fb "opencode_api" false ] ];
  res "flg_res_local_only_cfg_on_dev" "dev" None
    [ doc [ fb "opencode_api" true ] ];
  (* --- resolve_flags: getenv consultation --- *)
  let getenv_calls = ref [] in
  let counting_getenv name =
    getenv_calls := !getenv_calls @ [ name ];
    Some "artifacts"
  in
  pst "flg_res_getenv_counting"
    (SS.resolve_flags ~getenv:counting_getenv ~channel:"prod" []);
  pl "flg_res_getenv_calls" !getenv_calls;
  (* --- flag_ui_json --- *)
  pj "flg_ui_json_local"
    (SS.flag_ui_json (SS.resolve_flags ~getenv:(getenv_of None)
         ~channel:"local" []));
  pj "flg_ui_json_prod"
    (SS.flag_ui_json (SS.resolve_flags ~getenv:(getenv_of None)
         ~channel:"prod" []));
  pj "flg_ui_json_custom"
    (SS.flag_ui_json
       [
         ("full_codemode", { SS.enabled = true; source = "env" });
         ("full_codemode", { SS.enabled = false; source = "config" });
         ("env_secrets", { SS.enabled = true; source = "config" });
         ("unknown", { SS.enabled = true; source = "env" });
       ]);
  pj "flg_ui_json_empty" (SS.flag_ui_json []);
  (* --- flag_service: make close-the-gap refresh --- *)
  let log = ref [] in
  let note s = log := !log @ [ s ] in
  let entries_ref = ref [ doc [ fb "artifacts" true ] ] in
  let env_ref = ref None in
  let entries_calls = ref 0 in
  let getenv_calls2 = ref 0 in
  let cb_ref = ref (fun () -> ()) in
  let subscribe_calls = ref 0 in
  let svc =
    FS.make
      ~entries:(fun () ->
        incr entries_calls;
        !entries_ref)
      ~channel:"prod"
      ~getenv:(fun name ->
        incr getenv_calls2;
        getenv_of !env_ref name)
      ~subscribe_updated:(fun cb ->
        incr subscribe_calls;
        cb_ref := cb;
        (* config.updated lands between initial read and the
           gap-closing refresh *)
        entries_ref := [ doc [ fb "todo" true ] ])
      ()
  in
  pi "flg_svc_make_entries_calls" !entries_calls;
  pi "flg_svc_make_getenv_calls" !getenv_calls2;
  pi "flg_svc_make_subscribe_calls" !subscribe_calls;
  pst "flg_svc_make_current" (FS.current svc);
  (* synchronous fire during subscribe, then make refreshes again *)
  let entries_ref_b = ref [ doc [ fb "artifacts" true ] ] in
  let entries_calls_b = ref 0 in
  let svc_b =
    FS.make
      ~entries:(fun () ->
        incr entries_calls_b;
        !entries_ref_b)
      ~channel:"prod" ~getenv:(getenv_of None)
      ~subscribe_updated:(fun cb ->
        entries_ref_b := [ doc [ fb "machines" true ] ];
        cb ())
      ()
  in
  pi "flg_svc_make_sync_entries_calls" !entries_calls_b;
  pst "flg_svc_make_sync_current" (FS.current svc_b);
  (* --- flag_service: lifecycle, changed flips, subscriber order --- *)
  let entries_ref = ref [] in
  let env_ref = ref None in
  let entries_calls = ref 0 in
  let cb_ref = ref (fun () -> ()) in
  let svc =
    FS.make
      ~entries:(fun () ->
        incr entries_calls;
        !entries_ref)
      ~channel:"local"
      ~getenv:(fun name -> getenv_of !env_ref name)
      ~subscribe_updated:(fun cb -> cb_ref := cb)
      ()
  in
  pi "flg_svc_life_entries_calls_make" !entries_calls;
  pst "flg_svc_life_current_make" (FS.current svc);
  FS.on_changes svc (fun keys -> note ("s1:" ^ String.concat "," keys));
  FS.on_changes svc (fun keys -> note ("s2:" ^ String.concat "," keys));
  !cb_ref ();
  pl "flg_svc_life_log_nochange" !log;
  entries_ref := [ doc [ fb "artifacts" false ] ];
  !cb_ref ();
  pl "flg_svc_life_log_flip_off" !log;
  !cb_ref ();
  pl "flg_svc_life_log_repeat" !log;
  (* source-only change: enabled stays off, no notification *)
  entries_ref := [];
  env_ref := Some "-artifacts";
  !cb_ref ();
  pl "flg_svc_life_log_source_only" !log;
  pst "flg_svc_life_current_source_only" (FS.current svc);
  env_ref := None;
  entries_ref := [ doc [ fb "todo" true ] ];
  !cb_ref ();
  pl "flg_svc_life_log_flip_two" !log;
  (* enabled/all resolve fresh; current stays stale until refresh *)
  entries_ref := [ doc [ fb "artifacts" false ] ];
  pb "flg_svc_life_enabled_fresh" (FS.enabled svc "artifacts");
  pb "flg_svc_life_enabled_todo_fresh" (FS.enabled svc "todo");
  pb "flg_svc_life_enabled_unknown" (FS.enabled svc "unknown");
  pb "flg_svc_life_enabled_all_key" (FS.enabled svc "all");
  pst "flg_svc_life_all_fresh" (FS.all svc);
  pst "flg_svc_life_current_stale" (FS.current svc);
  !cb_ref ();
  pl "flg_svc_life_log_after_stale" !log;
  (* late subscriber sees only later flips, in registration order *)
  FS.on_changes svc (fun keys -> note ("s3:" ^ String.concat "," keys));
  entries_ref := [];
  FS.refresh svc;
  pl "flg_svc_life_log_late_sub" !log;
  pst "flg_svc_life_current_final" (FS.current svc);
  pi "flg_svc_life_entries_calls_final" !entries_calls;
  (* env-only flip through the updated callback *)
  env_ref := Some "-artifacts,-machines,todo";
  !cb_ref ();
  pl "flg_svc_life_log_env_flip" !log;
  pst "flg_svc_life_current_env_flip" (FS.current svc);
  (* --- flag_service: reentrant subscriber --- *)
  let log = ref [] in
  let note s = log := !log @ [ s ] in
  let entries_ref = ref [] in
  let cb_ref = ref (fun () -> ()) in
  let svc =
    FS.make ~entries:(fun () -> !entries_ref) ~channel:"prod"
      ~getenv:(getenv_of None)
      ~subscribe_updated:(fun cb -> cb_ref := cb)
      ()
  in
  let reentered = ref false in
  FS.on_changes svc (fun keys ->
      note ("r1:" ^ String.concat "," keys);
      if not !reentered then begin
        reentered := true;
        entries_ref := [];
        !cb_ref ()
      end);
  FS.on_changes svc (fun keys ->
      note ("r2:" ^ String.concat "," keys);
      (* registering during notify: not called this round *)
      FS.on_changes svc (fun keys2 ->
          note ("r3:" ^ String.concat "," keys2)));
  entries_ref := [ doc [ fb "artifacts" true ] ];
  !cb_ref ();
  pl "flg_svc_reenter_log1" !log;
  entries_ref := [ doc [ fb "artifacts" true; fb "machines" true ] ];
  !cb_ref ();
  pl "flg_svc_reenter_log2" !log;
  pst "flg_svc_reenter_current" (FS.current svc);
  (* --- start_session_search --- *)
  p "flg_session_search_id" FS.session_search_id;
  let starts = ref 0 in
  let entries_ref = ref [ doc [ fb "sqlite_fts" true ] ] in
  let env_ref = ref None in
  let cb_ref = ref (fun () -> ()) in
  let svc =
    FS.make ~entries:(fun () -> !entries_ref) ~channel:"prod"
      ~getenv:(fun name -> getenv_of !env_ref name)
      ~subscribe_updated:(fun cb -> cb_ref := cb)
      ()
  in
  FS.start_session_search ~flags:svc ~start:(fun () -> incr starts);
  pi "flg_search_starts_initial_on" !starts;
  !cb_ref ();
  pi "flg_search_starts_nochange" !starts;
  entries_ref := [ doc [ fb "sqlite_fts" true; fb "artifacts" true ] ];
  !cb_ref ();
  pi "flg_search_starts_unrelated" !starts;
  entries_ref := [];
  env_ref := Some "sqlite_fts";
  !cb_ref ();
  pi "flg_search_starts_source_only" !starts;
  env_ref := None;
  !cb_ref ();
  pi "flg_search_starts_flip_off" !starts;
  entries_ref := [ doc [ fb "sqlite_fts" true ] ];
  !cb_ref ();
  pi "flg_search_starts_flip_on_again" !starts;
  (* initial off *)
  let starts = ref 0 in
  let entries_ref = ref [] in
  let cb_ref = ref (fun () -> ()) in
  let svc =
    FS.make ~entries:(fun () -> !entries_ref) ~channel:"prod"
      ~getenv:(getenv_of None)
      ~subscribe_updated:(fun cb -> cb_ref := cb)
      ()
  in
  FS.start_session_search ~flags:svc ~start:(fun () -> incr starts);
  pi "flg_search_off_starts_initial" !starts;
  entries_ref := [ doc [ fb "artifacts" true ] ];
  !cb_ref ();
  pi "flg_search_off_starts_unrelated" !starts;
  entries_ref := [ doc [ fb "artifacts" true; fb "sqlite_fts" true ] ];
  !cb_ref ();
  pi "flg_search_off_starts_flip_on" !starts;
  (* earlier subscriber mutates entries before the search
     subscriber runs: apply() resolves fresh and sees it off *)
  let starts = ref 0 in
  let entries_ref = ref [] in
  let cb_ref = ref (fun () -> ()) in
  let svc =
    FS.make ~entries:(fun () -> !entries_ref) ~channel:"prod"
      ~getenv:(getenv_of None)
      ~subscribe_updated:(fun cb -> cb_ref := cb)
      ()
  in
  FS.on_changes svc (fun _ -> entries_ref := []);
  FS.start_session_search ~flags:svc ~start:(fun () -> incr starts);
  entries_ref := [ doc [ fb "sqlite_fts" true ] ];
  !cb_ref ();
  pi "flg_search_race_starts" !starts;
  pst "flg_search_race_current" (FS.current svc);
  (* --- gated_tools_of_flags --- *)
  let gated label flags =
    let tools = FS.gated_tools_of_flags flags in
    pl (label ^ ".registered") tools.FS.registered;
    pl (label ^ ".direct") tools.FS.direct
  in
  let on key = (key, { SS.enabled = true; source = "config" }) in
  let off key = (key, { SS.enabled = false; source = "config" }) in
  gated "flg_gated_none" [];
  gated "flg_gated_artifacts" [ on "artifacts" ];
  gated "flg_gated_todo" [ on "todo" ];
  gated "flg_gated_full" [ on "full_codemode" ];
  gated "flg_gated_all_three"
    [ on "artifacts"; on "todo"; on "full_codemode" ];
  gated "flg_gated_wait_only" [ on "codemode_wait" ];
  gated "flg_gated_dup_first_off" [ off "artifacts"; on "artifacts" ];
  gated "flg_gated_dup_first_on" [ on "artifacts"; off "artifacts" ];
  gated "flg_gated_unknown" [ on "unknown"; on "sqlite_fts" ];
  gated "flg_gated_resolved_local"
    (SS.resolve_flags ~getenv:(getenv_of None) ~channel:"local" []);
  gated "flg_gated_resolved_prod"
    (SS.resolve_flags ~getenv:(getenv_of None) ~channel:"prod" []);
  (* --- gated_snapshot_changed: ten keys --- *)
  let snapshot_keys =
    [
      "todo";
      "artifacts";
      "full_codemode";
      "codemode_wait";
      "env_secrets";
      "sqlite_fts";
      "machines";
      "home_memory";
      "project_overlay";
      "opencode_api";
    ]
  in
  List.iter
    (fun key ->
      pb ("flg_snap_flip_" ^ key)
        (FS.gated_snapshot_changed [] [ on key ]);
      pb ("flg_snap_flip_back_" ^ key)
        (FS.gated_snapshot_changed [ on key ] []))
    snapshot_keys;
  pb "flg_snap_same" (FS.gated_snapshot_changed [ on "todo" ] [ on "todo" ]);
  pb "flg_snap_unrelated"
    (FS.gated_snapshot_changed [] [ on "media_blob" ]);
  pb "flg_snap_unrelated2"
    (FS.gated_snapshot_changed [ on "sidebar_multi_select" ] []);
  pb "flg_snap_source_only"
    (FS.gated_snapshot_changed
       [ ("todo", { SS.enabled = true; source = "env" }) ]
       [ ("todo", { SS.enabled = true; source = "config" }) ]);
  pb "flg_snap_dup_first_on"
    (FS.gated_snapshot_changed [ on "todo"; off "todo" ] [ off "todo" ]);
  pb "flg_snap_dup_first_off"
    (FS.gated_snapshot_changed [ off "todo"; on "todo" ] []);
  (* --- registry rebuild counting --- *)
  let registry = FS.make_registry [] in
  pi "flg_reg_rebuilds_make" (FS.registry_rebuilds registry);
  pl "flg_reg_gated_make" (FS.registry_gated registry).FS.registered;
  pb "flg_reg_refresh_same" (FS.refresh_registry registry []);
  pi "flg_reg_rebuilds_same" (FS.registry_rebuilds registry);
  pb "flg_reg_refresh_unrelated"
    (FS.refresh_registry registry [ on "media_blob" ]);
  pi "flg_reg_rebuilds_unrelated" (FS.registry_rebuilds registry);
  pb "flg_reg_refresh_unrelated_back" (FS.refresh_registry registry []);
  pb "flg_reg_refresh_todo" (FS.refresh_registry registry [ on "todo" ]);
  pi "flg_reg_rebuilds_todo" (FS.registry_rebuilds registry);
  pl "flg_reg_gated_todo" (FS.registry_gated registry).FS.registered;
  pl "flg_reg_direct_todo" (FS.registry_gated registry).FS.direct;
  pb "flg_reg_refresh_todo_artifacts"
    (FS.refresh_registry registry [ on "todo"; on "artifacts" ]);
  pi "flg_reg_rebuilds_todo_artifacts" (FS.registry_rebuilds registry);
  pb "flg_reg_refresh_identical"
    (FS.refresh_registry registry [ on "todo"; on "artifacts" ]);
  pi "flg_reg_rebuilds_identical" (FS.registry_rebuilds registry);
  pb "flg_reg_refresh_artifacts_off"
    (FS.refresh_registry registry [ on "todo" ]);
  pi "flg_reg_rebuilds_final" (FS.registry_rebuilds registry);
  pl "flg_reg_gated_final" (FS.registry_gated registry).FS.registered;
  (* registry over a resolved local snapshot, then prod *)
  let local_flags =
    SS.resolve_flags ~getenv:(getenv_of None) ~channel:"local" []
  in
  let prod_flags =
    SS.resolve_flags ~getenv:(getenv_of None) ~channel:"prod" []
  in
  let registry = FS.make_registry local_flags in
  pi "flg_reg_local_rebuilds_make" (FS.registry_rebuilds registry);
  pl "flg_reg_local_registered" (FS.registry_gated registry).FS.registered;
  pb "flg_reg_local_to_prod" (FS.refresh_registry registry prod_flags);
  pi "flg_reg_local_rebuilds_prod" (FS.registry_rebuilds registry);
  pl "flg_reg_prod_registered" (FS.registry_gated registry).FS.registered;
  pb "flg_reg_prod_to_prod" (FS.refresh_registry registry prod_flags)

let () = flg_run ()
