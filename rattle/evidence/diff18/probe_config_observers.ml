(* Probe: pin Config_observers oracle semantics before the
   Rattle port (slice 18). config_observers.ml / json.ml /
   tool_output.ml / shell_select.ml / which_util.ml are
   verbatim copies of cat-sla lib; tui_util.ml is the diff17
   graphemes subset stub (tool_output dependency); config.ml
   is the Config.t shell/snapshots/extra subset substitute;
   snapshot.ml is the verbatim type/create/reload/transform/
   enabled extract. The scenario body cfg_run is reused as
   oracle_config.inc for the differential. *)

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)

let po label = function
  | None -> Printf.printf "%s None\n" label
  | Some s -> p label s

let pj label j = p label (Json.to_string j)

let cfg_run () =
  let module CO = Config_observers in
  let pi label n = Printf.printf "%s %d\n" label n in
  let pb label b = Printf.printf "%s %b\n" label b in
  let poi label = function
    | None -> Printf.printf "%s None\n" label
    | Some n -> pi label n
  in
  let pob label = function
    | None -> Printf.printf "%s None\n" label
    | Some b -> pb label b
  in
  let pl label xs =
    pi (label ^ ".n") (List.length xs);
    List.iteri (fun i s -> p (label ^ "." ^ string_of_int i) s) xs
  in
  let js s = Json.String s in
  let jn s = Json.Number s in
  let ji n = Json.Number (string_of_int n) in
  let jb b = Json.Bool b in
  let jobj fields = Json.Object fields in
  let jarr items = Json.Array items in
  let ex k v = (k, v) in
  let mkcfg ?shell ?snapshots ?(extra = []) () : Config.t =
    { Config.shell; snapshots; extra }
  in
  let doc ?shell ?snapshots ?extra () =
    CO.Document (mkcfg ?shell ?snapshots ?extra ())
  in
  let integ ?shell ?snapshots ?extra () =
    CO.Integration_document (mkcfg ?shell ?snapshots ?extra ())
  in
  let dir s = CO.Directory s in
  let loaded_of entries : CO.loaded = { CO.entries } in
  let describe entries =
    List.map
      (fun entry ->
        let tag kind c =
          kind ^ ":"
          ^ (match c.Config.shell with Some s -> s | None -> "-")
          ^ ":"
          ^ String.concat "," (List.map fst c.Config.extra)
        in
        match entry with
        | CO.Document c -> tag "D" c
        | CO.Integration_document c -> tag "I" c
        | CO.Directory path -> "Dir:" ^ path)
      entries
  in
  (* --- ids, document/info_of/extra/latest --- *)
  p "cfg_id_shell" CO.shell_id;
  p "cfg_id_websearch" CO.websearch_id;
  p "cfg_id_tool_output" CO.tool_output_id;
  p "cfg_id_snapshot" CO.snapshot_id;
  p "cfg_id_image" CO.image_id;
  p "cfg_id_compaction" CO.compaction_id;
  p "cfg_id_location_watcher" CO.location_watcher_id;
  p "cfg_id_worktree" CO.worktree_id;
  let c1 = mkcfg ~shell:"sh1" ~snapshots:true
      ~extra:[ ex "k" (ji 1); ex "k" (ji 2); ex "n" Json.Null ] () in
  (match CO.info_of (CO.document c1) with
   | Some c -> po "cfg_info_document_shell" c.Config.shell
   | None -> p "cfg_info_document_shell" "none");
  pb "cfg_info_directory_none" (CO.info_of (dir "/x") = None);
  (match CO.info_of (integ ~shell:"ish" ()) with
   | Some c -> po "cfg_info_integration_shell" c.Config.shell
   | None -> p "cfg_info_integration_shell" "none");
  (match CO.extra "k" c1 with
   | Some j -> pj "cfg_extra_dup_first" j
   | None -> p "cfg_extra_dup_first" "none");
  (match CO.extra "n" c1 with
   | Some j -> pj "cfg_extra_null_present" j
   | None -> p "cfg_extra_null_present" "none");
  pb "cfg_extra_absent" (CO.extra "zzz" c1 = None);
  let latest_shell entries = CO.latest (fun c -> c.Config.shell) entries in
  po "cfg_latest_empty" (latest_shell []);
  po "cfg_latest_last_some"
    (latest_shell [ doc ~shell:"a" (); doc (); doc ~shell:"b" () ]);
  po "cfg_latest_none_tail"
    (latest_shell [ doc ~shell:"a" (); doc (); dir "/d" ]);
  po "cfg_latest_integration_counts"
    (latest_shell [ doc ~shell:"a" (); integ ~shell:"i" () ]);
  po "cfg_latest_directory_only" (latest_shell [ dir "/d" ]);
  pob "cfg_latest_snapshots"
    (CO.latest (fun c -> c.Config.snapshots)
       [ doc ~snapshots:true (); doc (); doc ~snapshots:false () ]);
  (match
     CO.latest (CO.extra "k")
       [ doc ~extra:[ ex "k" (ji 1) ] ();
         doc ~extra:[ ex "other" (ji 9) ] ();
         integ ~extra:[ ex "k" Json.Null ] () ]
   with
   | Some j -> pj "cfg_latest_extra_null_wins" j
   | None -> p "cfg_latest_extra_null_wins" "none");
  (* --- layers --- *)
  let media v = [ ex "media" v ] in
  let layers_case label entries =
    pl label (describe (CO.layers entries "media"))
  in
  layers_case "cfg_layers_empty" [];
  layers_case "cfg_layers_integ_then_doc"
    [ integ ~shell:"i" ~extra:(media (ji 1)) ();
      doc ~shell:"d" ~extra:(media (ji 2)) () ];
  layers_case "cfg_layers_doc_then_integ"
    [ doc ~shell:"d" ~extra:(media (ji 1)) ();
      integ ~shell:"i" ~extra:(media (ji 2)) () ];
  layers_case "cfg_layers_two_integ"
    [ integ ~shell:"i1" ~extra:(media (ji 1)) ();
      integ ~shell:"i2" ~extra:(media (ji 2)) () ];
  layers_case "cfg_layers_integ_nokey_doc_key"
    [ integ ~shell:"i" ();
      doc ~shell:"d" ~extra:(media (ji 2)) () ];
  layers_case "cfg_layers_no_key_at_all"
    [ doc ~shell:"d" (); integ ~shell:"i" () ];
  layers_case "cfg_layers_integ_key_doc_nokey"
    [ integ ~shell:"i" ~extra:(media (ji 1)) (); doc ~shell:"d" () ];
  layers_case "cfg_layers_dirs_around_integ"
    [ dir "/a"; integ ~shell:"i" ~extra:(media (ji 1)) (); dir "/b" ];
  layers_case "cfg_layers_integ_doc_integ_nokey"
    [ integ ~shell:"i1" ~extra:(media (ji 1)) ();
      doc ~shell:"d" ~extra:(media (ji 2)) ();
      integ ~shell:"i2" () ];
  layers_case "cfg_layers_null_value_counts"
    [ integ ~shell:"i" ~extra:(media (ji 1)) ();
      doc ~shell:"d" ~extra:[ ex "media" Json.Null ] () ];
  pl "cfg_layers_other_key"
    (describe
       (CO.layers
          [ integ ~shell:"i" ~extra:(media (ji 1)) ();
            doc ~shell:"d" ~extra:[ ex "compaction" (ji 2) ] () ]
          "compaction"));
  (* --- observe: initial/subscribe/re-read race, no select --- *)
  let log = ref [] in
  let note s = log := !log @ [ s ] in
  let calls = ref 0 in
  let current = ref [ doc ~shell:"third" () ] in
  let entries_fn () =
    incr calls;
    note ("entries" ^ string_of_int !calls);
    match !calls with
    | 1 -> [ doc ~shell:"first" () ]
    | 2 -> [ doc ~shell:"second" () ]
    | _ -> !current
  in
  let refresh_ref = ref (fun () -> ()) in
  let reloads = ref 0 in
  let loaded =
    CO.observe ~entries:entries_fn
      ~subscribe:(fun refresh ->
        note "subscribe";
        refresh_ref := refresh)
      ~reload:(fun () -> incr reloads)
      ()
  in
  pl "cfg_observe_log" !log;
  pi "cfg_observe_calls" !calls;
  po "cfg_observe_loaded_is_reread" (latest_shell loaded.CO.entries);
  pi "cfg_observe_reloads_initial" !reloads;
  !refresh_ref ();
  pi "cfg_observe_noselect_reload1" !reloads;
  po "cfg_observe_noselect_loaded" (latest_shell loaded.CO.entries);
  !refresh_ref ();
  pi "cfg_observe_noselect_reload_same" !reloads;
  current := [ doc ~shell:"fourth" () ];
  !refresh_ref ();
  pi "cfg_observe_noselect_reload_changed" !reloads;
  po "cfg_observe_noselect_loaded4" (latest_shell loaded.CO.entries);
  (* observe with select: reload only on slice change *)
  let current2 =
    ref [ doc ~shell:"a" ~extra:[ ex "tag" (ji 1) ] () ]
  in
  let refresh2 = ref (fun () -> ()) in
  let reloads2 = ref 0 in
  let loaded2 =
    CO.observe ~entries:(fun () -> !current2)
      ~subscribe:(fun r -> refresh2 := r)
      ~reload:(fun () -> incr reloads2)
      ~select:(fun entries -> latest_shell entries)
      ()
  in
  pi "cfg_observe_select_initial_reloads" !reloads2;
  current2 := [ doc ~shell:"a" ~extra:[ ex "tag" (ji 2) ] () ];
  !refresh2 ();
  pi "cfg_observe_select_same_slice" !reloads2;
  (match CO.latest (CO.extra "tag") loaded2.CO.entries with
   | Some j -> pj "cfg_observe_select_loaded_updated_anyway" j
   | None -> p "cfg_observe_select_loaded_updated_anyway" "none");
  current2 := [ doc ~shell:"b" ~extra:[ ex "tag" (ji 2) ] () ];
  !refresh2 ();
  pi "cfg_observe_select_changed" !reloads2;
  !refresh2 ();
  pi "cfg_observe_select_changed_again_same" !reloads2;
  current2 := [ doc () ];
  !refresh2 ();
  pi "cfg_observe_select_to_none" !reloads2;
  (* select structural equality: Number raw 1 vs 1.0 differ *)
  let current3 = ref [ doc ~extra:[ ex "x" (jn "1") ] () ] in
  let refresh3 = ref (fun () -> ()) in
  let reloads3 = ref 0 in
  let _loaded3 =
    CO.observe ~entries:(fun () -> !current3)
      ~subscribe:(fun r -> refresh3 := r)
      ~reload:(fun () -> incr reloads3)
      ~select:(fun entries -> CO.latest (CO.extra "x") entries)
      ()
  in
  current3 := [ doc ~extra:[ ex "x" (jn "1.0") ] () ];
  !refresh3 ();
  pi "cfg_observe_select_number_raw" !reloads3;
  current3 := [ doc ~extra:[ ex "x" (jn "1.0") ] () ];
  !refresh3 ();
  pi "cfg_observe_select_number_same" !reloads3;
  (* synchronous refresh during subscribe *)
  let seq = ref [ [ doc ~shell:"a" () ]; [ doc ~shell:"b" () ];
                  [ doc ~shell:"c" () ] ] in
  let entries_seq () =
    match !seq with
    | head :: tail -> seq := tail; head
    | [] -> [ doc ~shell:"c" () ]
  in
  let refresh4 = ref (fun () -> ()) in
  let reloads4 = ref 0 in
  let loaded4 =
    CO.observe ~entries:entries_seq
      ~subscribe:(fun r -> refresh4 := r; r ())
      ~reload:(fun () -> incr reloads4)
      ~select:(fun entries -> latest_shell entries)
      ()
  in
  pi "cfg_observe_sync_refresh_reloads" !reloads4;
  po "cfg_observe_sync_refresh_loaded" (latest_shell loaded4.CO.entries);
  !refresh4 ();
  pi "cfg_observe_sync_refresh_after" !reloads4;
  (* reload observes already-updated loaded *)
  let current5 = ref [ doc ~shell:"one" () ] in
  let refresh5 = ref (fun () -> ()) in
  let loaded5_cell = ref None in
  let seen_in_reload = ref [] in
  let loaded5 =
    CO.observe ~entries:(fun () -> !current5)
      ~subscribe:(fun r -> refresh5 := r)
      ~reload:(fun () ->
        match !loaded5_cell with
        | Some l ->
            seen_in_reload :=
              !seen_in_reload
              @ [ (match latest_shell l.CO.entries with
                   | Some s -> s
                   | None -> "none") ]
        | None -> seen_in_reload := !seen_in_reload @ [ "unbound" ])
      ()
  in
  loaded5_cell := Some loaded5;
  current5 := [ doc ~shell:"two" () ];
  !refresh5 ();
  pl "cfg_observe_reload_sees_updated" !seen_in_reload;
  (* --- is_directory_source --- *)
  let ids_case label entries file names =
    pb label (CO.is_directory_source entries file names)
  in
  let cfg_entries = [ dir "/cfg"; doc ~shell:"d" (); dir "rel"; dir "" ] in
  let names = [ "opencode"; ".opencode" ] in
  ids_case "cfg_ids_root_itself" cfg_entries "/cfg/opencode" names;
  ids_case "cfg_ids_child" cfg_entries "/cfg/opencode/x.json" names;
  ids_case "cfg_ids_deep_child" cfg_entries "/cfg/.opencode/a/b" names;
  ids_case "cfg_ids_prefix_trap" cfg_entries "/cfg/opencode2" names;
  ids_case "cfg_ids_prefix_trap_child" cfg_entries "/cfg/opencode2/x" names;
  ids_case "cfg_ids_parent" cfg_entries "/cfg" names;
  ids_case "cfg_ids_parent_slash" cfg_entries "/cfg/" names;
  ids_case "cfg_ids_double_slash" cfg_entries "/cfg//opencode" names;
  ids_case "cfg_ids_relative_dir" cfg_entries "rel/opencode/a" names;
  ids_case "cfg_ids_empty_dir" cfg_entries "opencode" names;
  ids_case "cfg_ids_empty_dir_child" cfg_entries "opencode/x" names;
  ids_case "cfg_ids_empty_dir_trap" cfg_entries "opencode2" names;
  ids_case "cfg_ids_no_directory" [ doc () ] "/cfg/opencode" names;
  ids_case "cfg_ids_no_names" cfg_entries "/cfg/opencode" [];
  ids_case "cfg_ids_empty_name_root" [ dir "/cfg" ] "/cfg/" [ "" ];
  ids_case "cfg_ids_empty_name_child" [ dir "/cfg" ] "/cfg/x" [ "" ];
  ids_case "cfg_ids_empty_name_double" [ dir "/cfg" ] "/cfg//x" [ "" ];
  ids_case "cfg_ids_trailing_slash_dir" [ dir "/cfg/" ]
    "/cfg/opencode/x" names;
  ids_case "cfg_ids_name_with_slash" [ dir "/cfg" ] "/cfg/a/b/c" [ "a/b" ];
  ids_case "cfg_ids_name_absolute" [ dir "/cfg" ] "/cfg//abs" [ "/abs" ];
  ids_case "cfg_ids_name_absolute_miss" [ dir "/cfg" ] "/cfg/abs" [ "/abs" ];
  ids_case "cfg_ids_root_slash_dir" [ dir "/" ] "/opencode/x" names;
  ids_case "cfg_ids_case_sensitive" cfg_entries "/cfg/OpenCode/x" names;
  ids_case "cfg_ids_dotdot" cfg_entries "/cfg/opencode/../secret" names;
  (* --- observe_sources + flush --- *)
  let slog = ref [] in
  let snote s = slog := !slog @ [ s ] in
  let src_entries = ref [ dir "/cfg" ] in
  let src_entries_calls = ref 0 in
  let load_calls = ref 0 in
  let src_reloads = ref 0 in
  let change_cb = ref (fun _ -> ()) in
  let updated_cb = ref (fun () -> ()) in
  let reenter = ref false in
  let sources =
    CO.observe_sources
      ~entries:(fun () -> incr src_entries_calls; !src_entries)
      ~directories:[ "opencode"; ".opencode" ]
      ~load:(fun () ->
        incr load_calls;
        snote ("load" ^ string_of_int !load_calls);
        [ "doc" ^ string_of_int !load_calls ])
      ~reload:(fun () ->
        incr src_reloads;
        snote ("reload" ^ string_of_int !src_reloads);
        if !reenter then begin
          reenter := false;
          !updated_cb ()
        end)
      ~subscribe_updated:(fun cb -> snote "sub_updated"; updated_cb := cb)
      ~subscribe_changes:(fun cb -> snote "sub_changes"; change_cb := cb)
  in
  pl "cfg_sources_log_initial" !slog;
  pl "cfg_sources_loaded_initial" !(sources.CO.loaded_documents);
  pb "cfg_sources_pending_initial" sources.CO.pending;
  pi "cfg_sources_entries_calls_initial" !src_entries_calls;
  CO.flush_sources sources;
  pi "cfg_sources_flush_no_pending_loads" !load_calls;
  !change_cb "/elsewhere/opencode/x";
  pb "cfg_sources_pending_nonmatch" sources.CO.pending;
  CO.flush_sources sources;
  pi "cfg_sources_flush_nonmatch_loads" !load_calls;
  !change_cb "/cfg/opencode/a.json";
  !change_cb "/cfg/.opencode/b";
  !updated_cb ();
  pb "cfg_sources_pending_match" sources.CO.pending;
  pi "cfg_sources_entries_calls_events" !src_entries_calls;
  CO.flush_sources sources;
  pi "cfg_sources_flush_merged_loads" !load_calls;
  pi "cfg_sources_flush_merged_reloads" !src_reloads;
  pl "cfg_sources_loaded_after_flush" !(sources.CO.loaded_documents);
  pb "cfg_sources_pending_after_flush" sources.CO.pending;
  CO.flush_sources sources;
  pi "cfg_sources_flush_again_loads" !load_calls;
  !updated_cb ();
  pb "cfg_sources_pending_updated_only" sources.CO.pending;
  CO.flush_sources sources;
  pi "cfg_sources_updated_only_reloads" !src_reloads;
  src_entries := [ dir "/other" ];
  !change_cb "/cfg/opencode/a";
  pb "cfg_sources_entries_reread_old" sources.CO.pending;
  !change_cb "/other/opencode/a";
  pb "cfg_sources_entries_reread_new" sources.CO.pending;
  CO.flush_sources sources;
  pi "cfg_sources_reread_reloads" !src_reloads;
  reenter := true;
  !updated_cb ();
  CO.flush_sources sources;
  pb "cfg_sources_reentrant_pending" sources.CO.pending;
  pi "cfg_sources_reentrant_reloads1" !src_reloads;
  CO.flush_sources sources;
  pi "cfg_sources_reentrant_reloads2" !src_reloads;
  pl "cfg_sources_log_final" !slog;
  (* synchronous notify during subscribe *)
  let slog2 = ref [] in
  let load2 = ref 0 in
  let reload2 = ref 0 in
  let sources2 =
    CO.observe_sources
      ~entries:(fun () -> [ dir "/cfg" ])
      ~directories:[ "opencode" ]
      ~load:(fun () ->
        incr load2;
        slog2 := !slog2 @ [ "load" ^ string_of_int !load2 ];
        [ "d" ^ string_of_int !load2 ])
      ~reload:(fun () -> incr reload2)
      ~subscribe_updated:(fun cb ->
        slog2 := !slog2 @ [ "sub_updated" ];
        cb ())
      ~subscribe_changes:(fun cb ->
        slog2 := !slog2 @ [ "sub_changes" ];
        cb "/cfg/opencode/x")
  in
  pl "cfg_sources_sync_log" !slog2;
  pb "cfg_sources_sync_pending" sources2.CO.pending;
  pl "cfg_sources_sync_loaded" !(sources2.CO.loaded_documents);
  CO.flush_sources sources2;
  pi "cfg_sources_sync_flush_loads" !load2;
  pi "cfg_sources_sync_flush_reloads" !reload2;
  (* --- apply_shell --- *)
  let upd = ref 0 in
  let svc = Shell_select.create ~on_updated:(fun () -> incr upd) () in
  let shell_loaded =
    loaded_of [ doc ~shell:"/bin/old" (); dir "/d"; doc ();
                integ ~shell:"/bin/integ" () ]
  in
  CO.apply_shell svc shell_loaded;
  po "cfg_shell_latest" svc.Shell_select.shell;
  pi "cfg_shell_upd1" !upd;
  shell_loaded.CO.entries <- [ doc ~shell:"/bin/b" () ];
  Shell_select.reload svc;
  po "cfg_shell_replay_new" svc.Shell_select.shell;
  pi "cfg_shell_upd2" !upd;
  shell_loaded.CO.entries <- [ doc () ];
  Shell_select.reload svc;
  po "cfg_shell_none_clears" svc.Shell_select.shell;
  pi "cfg_shell_upd3" !upd;
  Shell_select.reload svc;
  pi "cfg_shell_upd_no_change" !upd;
  Shell_select.transform svc (fun configure -> configure "/bin/manual");
  po "cfg_shell_manual_after" svc.Shell_select.shell;
  shell_loaded.CO.entries <- [ doc ~shell:"/bin/c" () ];
  Shell_select.reload svc;
  po "cfg_shell_manual_still_last" svc.Shell_select.shell;
  let svc2 = Shell_select.create () in
  Shell_select.transform svc2 (fun configure -> configure "/bin/manual");
  let shell_loaded2 = loaded_of [ doc ~shell:"/bin/cfg" () ] in
  CO.apply_shell svc2 shell_loaded2;
  po "cfg_shell_apply_after_manual" svc2.Shell_select.shell;
  shell_loaded2.CO.entries <- [ doc () ];
  Shell_select.reload svc2;
  po "cfg_shell_manual_survives_none" svc2.Shell_select.shell;
  CO.apply_shell svc2 shell_loaded2;
  po "cfg_shell_apply_twice_none" svc2.Shell_select.shell;
  (* --- apply_tool_output --- *)
  let tool_case label entries =
    let output = Tool_output.create ~data:"/data" () in
    CO.apply_tool_output output (loaded_of entries);
    pi (label ^ ".lines") output.Tool_output.limits.max_lines;
    pi (label ^ ".bytes") output.Tool_output.limits.max_bytes
  in
  let tool_extra v = [ ex "tool_output" v ] in
  tool_case "cfg_tool_none" [ doc () ];
  tool_case "cfg_tool_lines_only"
    [ doc ~extra:(tool_extra (jobj [ ("max_lines", ji 10) ])) () ];
  tool_case "cfg_tool_both"
    [ doc ~extra:(tool_extra
        (jobj [ ("max_lines", ji 10); ("max_bytes", ji 20) ])) () ];
  tool_case "cfg_tool_string_type"
    [ doc ~extra:(tool_extra
        (jobj [ ("max_lines", js "10"); ("max_bytes", ji 20) ])) () ];
  tool_case "cfg_tool_float_frac"
    [ doc ~extra:(tool_extra (jobj [ ("max_lines", jn "1.5") ])) () ];
  tool_case "cfg_tool_float_int"
    [ doc ~extra:(tool_extra (jobj [ ("max_lines", jn "2.0") ])) () ];
  tool_case "cfg_tool_bool_null"
    [ doc ~extra:(tool_extra
        (jobj [ ("max_lines", jb true); ("max_bytes", Json.Null) ])) () ];
  tool_case "cfg_tool_negative_zero"
    [ doc ~extra:(tool_extra
        (jobj [ ("max_lines", ji (-5)); ("max_bytes", ji 0) ])) () ];
  tool_case "cfg_tool_huge"
    [ doc ~extra:(tool_extra
        (jobj [ ("max_lines", jn "100000000000000000000") ])) () ];
  tool_case "cfg_tool_nonobject_string"
    [ doc ~extra:(tool_extra (js "x")) () ];
  tool_case "cfg_tool_nonobject_array"
    [ doc ~extra:(tool_extra (jarr [ ji 1 ])) () ];
  tool_case "cfg_tool_latest_whole_object"
    [ doc ~extra:(tool_extra
        (jobj [ ("max_lines", ji 5); ("max_bytes", ji 6) ])) ();
      doc ~extra:(tool_extra (jobj [ ("max_lines", ji 7) ])) () ];
  tool_case "cfg_tool_dup_extra_first"
    [ doc ~extra:[ ex "tool_output" (jobj [ ("max_lines", ji 5) ]);
                   ex "tool_output" (jobj [ ("max_lines", ji 9) ]) ] () ];
  tool_case "cfg_tool_dup_field_first"
    [ doc ~extra:(tool_extra
        (jobj [ ("max_lines", ji 5); ("max_lines", ji 9) ])) () ];
  tool_case "cfg_tool_integration_latest"
    [ doc ~extra:(tool_extra (jobj [ ("max_lines", ji 5) ])) ();
      integ ~extra:(tool_extra (jobj [ ("max_lines", ji 8) ])) () ];
  let output2 = Tool_output.create ~data:"/data" () in
  let tool_loaded =
    loaded_of [ doc ~extra:(tool_extra (jobj [ ("max_lines", ji 10) ])) () ]
  in
  Tool_output.transform output2 (fun limits ->
      Tool_output.configure ~max_bytes:111 limits);
  CO.apply_tool_output output2 tool_loaded;
  pi "cfg_tool_manual_before.lines" output2.Tool_output.limits.max_lines;
  pi "cfg_tool_manual_before.bytes" output2.Tool_output.limits.max_bytes;
  tool_loaded.CO.entries <-
    [ doc ~extra:(tool_extra (jobj [ ("max_bytes", ji 22) ])) () ];
  Tool_output.reload output2;
  pi "cfg_tool_replay.lines" output2.Tool_output.limits.max_lines;
  pi "cfg_tool_replay.bytes" output2.Tool_output.limits.max_bytes;
  let output3 = Tool_output.create ~data:"/data" () in
  CO.apply_tool_output output3
    (loaded_of
       [ doc ~extra:(tool_extra
           (jobj [ ("max_lines", ji 10); ("max_bytes", ji 20) ])) () ]);
  Tool_output.transform output3 (fun limits ->
      Tool_output.configure ~max_bytes:111 limits);
  pi "cfg_tool_manual_after.lines" output3.Tool_output.limits.max_lines;
  pi "cfg_tool_manual_after.bytes" output3.Tool_output.limits.max_bytes;
  (* --- apply_snapshot --- *)
  let snap_case label ?(local = true) ?(vcs = true) entries =
    let snap =
      Snapshot.create ~directory:"/d" ~project_directory:"/p" ~data:"/data"
        ~project_id:"pid" ~vcs_git:vcs ~local ()
    in
    CO.apply_snapshot snap (loaded_of entries);
    pb label (Snapshot.enabled snap)
  in
  snap_case "cfg_snap_false" [ doc ~snapshots:false () ];
  snap_case "cfg_snap_true" [ doc ~snapshots:true () ];
  snap_case "cfg_snap_none" [ doc () ];
  snap_case "cfg_snap_latest"
    [ doc ~snapshots:true (); doc (); integ ~snapshots:false () ];
  snap_case "cfg_snap_local_false" ~local:false [ doc ~snapshots:true () ];
  snap_case "cfg_snap_vcs_false" ~vcs:false [ doc ~snapshots:true () ];
  let snap2 =
    Snapshot.create ~directory:"/d" ~project_directory:"/p" ~data:"/data"
      ~project_id:"pid" ~vcs_git:true ()
  in
  let snap_loaded = loaded_of [ doc ~snapshots:false () ] in
  CO.apply_snapshot snap2 snap_loaded;
  pb "cfg_snap_replay_false" (Snapshot.enabled snap2);
  snap_loaded.CO.entries <- [ doc () ];
  Snapshot.reload snap2;
  pb "cfg_snap_replay_none_back_true" (Snapshot.enabled snap2);
  snap_loaded.CO.entries <- [ doc ~snapshots:false () ];
  Snapshot.reload snap2;
  pb "cfg_snap_replay_false_again" (Snapshot.enabled snap2);
  Snapshot.transform snap2 (fun configure -> configure true);
  pb "cfg_snap_manual_after" (Snapshot.enabled snap2);
  let snap3 =
    Snapshot.create ~directory:"/d" ~project_directory:"/p" ~data:"/data"
      ~project_id:"pid" ~vcs_git:true ()
  in
  Snapshot.transform snap3 (fun configure -> configure false);
  CO.apply_snapshot snap3 (loaded_of [ doc () ]);
  pb "cfg_snap_manual_before_none" (Snapshot.enabled snap3);
  (* --- websearch state --- *)
  let show_sel label = function
    | None -> p label "none"
    | Some CO.Disabled -> p label "disabled"
    | Some CO.Random -> p label "random"
    | Some (CO.Provider id) -> p label ("provider:" ^ id)
  in
  let show_default label ws =
    match CO.websearch_default ws with
    | Ok None -> p label "ok-none"
    | Ok (Some (id, name)) -> p label ("ok:" ^ id ^ "=" ^ name)
    | Error e -> p label ("err:" ^ e)
  in
  let show_ws label ws =
    show_sel (label ^ ".selection") (CO.websearch_selection ws);
    show_default (label ^ ".default") ws;
    pb (label ^ ".available") (CO.websearch_available ws);
    pl (label ^ ".providers")
      (List.map (fun (id, name) -> id ^ "=" ^ name)
         (CO.websearch_providers ws))
  in
  let ws0 = CO.websearch_create () in
  show_ws "cfg_ws_empty" ws0;
  CO.websearch_add ws0 "exa" "Exa";
  CO.websearch_add ws0 "brave" "Brave";
  CO.websearch_add ws0 "exa" "Exa Duplicate";
  show_ws "cfg_ws_added" ws0;
  pl "cfg_ws_insertion_order"
    (List.map (fun (id, name) -> id ^ "=" ^ name) ws0.CO.providers);
  let ws_sort = CO.websearch_create () in
  CO.websearch_add ws_sort "b" "Same";
  CO.websearch_add ws_sort "a" "Same";
  CO.websearch_add ws_sort "c" "apple";
  CO.websearch_add ws_sort "d" "Banana";
  CO.websearch_add ws_sort "e" "";
  pl "cfg_ws_sort_stable_case"
    (List.map (fun (id, name) -> id ^ "=" ^ name)
       (CO.websearch_providers ws_sort));
  (* stored fallback variants *)
  let stored_calls = ref 0 in
  let stored_value = ref None in
  let ws_stored =
    CO.websearch_create
      ~stored:(fun () -> incr stored_calls; !stored_value) ()
  in
  CO.websearch_add ws_stored "exa" "Exa";
  CO.websearch_add ws_stored "brave" "Brave";
  show_ws "cfg_ws_stored_none" ws_stored;
  pi "cfg_ws_stored_calls_none" !stored_calls;
  stored_value := Some (CO.Provider "brave");
  show_ws "cfg_ws_stored_provider" ws_stored;
  stored_value := Some (CO.Provider "ghost");
  show_ws "cfg_ws_stored_ghost" ws_stored;
  stored_value := Some CO.Disabled;
  show_ws "cfg_ws_stored_disabled" ws_stored;
  stored_value := Some CO.Random;
  show_ws "cfg_ws_stored_random" ws_stored;
  pi "cfg_ws_stored_calls_total" !stored_calls;
  (* transform-set selection vs stored *)
  let ws_sel =
    CO.websearch_create ~stored:(fun () -> Some (CO.Provider "exa")) ()
  in
  CO.websearch_add ws_sel "exa" "Exa";
  CO.websearch_add ws_sel "brave" "Brave";
  CO.websearch_transform ws_sel (fun editor ->
      editor.CO.selection <- Some (CO.Provider "brave"));
  show_ws "cfg_ws_transform_provider" ws_sel;
  let ws_ghost =
    CO.websearch_create ~stored:(fun () -> Some (CO.Provider "exa")) ()
  in
  CO.websearch_add ws_ghost "exa" "Exa";
  CO.websearch_transform ws_ghost (fun editor ->
      editor.CO.selection <- Some (CO.Provider "ghost"));
  show_ws "cfg_ws_transform_ghost_falls_back" ws_ghost;
  CO.websearch_add ws_ghost "ghost" "Ghost";
  show_sel "cfg_ws_ghost_added_later" (CO.websearch_selection ws_ghost);
  let ws_dis =
    CO.websearch_create ~stored:(fun () -> Some CO.Random) ()
  in
  CO.websearch_add ws_dis "exa" "Exa";
  CO.websearch_transform ws_dis (fun editor ->
      editor.CO.selection <- Some CO.Disabled);
  show_ws "cfg_ws_transform_disabled" ws_dis;
  let ws_rand = CO.websearch_create () in
  CO.websearch_transform ws_rand (fun editor ->
      editor.CO.selection <- Some CO.Random);
  show_ws "cfg_ws_random_no_providers" ws_rand;
  CO.websearch_add ws_rand "zeta" "Zeta";
  CO.websearch_add ws_rand "alpha" "Alpha";
  show_ws "cfg_ws_random_first_insertion" ws_rand;
  (* reload: selection reset, transforms replay in order,
     providers restored *)
  let order = ref [] in
  let ws_reload = CO.websearch_create () in
  CO.websearch_add ws_reload "exa" "Exa";
  CO.websearch_transform ws_reload (fun editor ->
      order := !order @ [ "first" ];
      CO.websearch_add editor "new" "New";
      editor.CO.selection <- Some (CO.Provider "new"));
  CO.websearch_transform ws_reload (fun editor ->
      order :=
        !order
        @ [ "second:"
            ^ String.concat "," (List.map fst editor.CO.providers) ]);
  pl "cfg_ws_reload_order" !order;
  pl "cfg_ws_reload_providers_restored"
    (List.map fst ws_reload.CO.providers);
  show_sel "cfg_ws_reload_selection_ghost" (CO.websearch_selection ws_reload);
  CO.websearch_reload ws_reload;
  pl "cfg_ws_reload_order_again" !order;
  (* transform appending during reload (nested transform) *)
  let nlog = ref [] in
  let appended = ref false in
  let ws_nested = CO.websearch_create () in
  CO.websearch_add ws_nested "exa" "Exa";
  CO.websearch_transform ws_nested (fun editor ->
      nlog := !nlog @ [ "e1" ];
      if not !appended then begin
        appended := true;
        CO.websearch_transform editor (fun editor2 ->
            nlog := !nlog @ [ "e2" ];
            editor2.CO.selection <- Some CO.Random)
      end);
  pl "cfg_ws_nested_log" !nlog;
  show_sel "cfg_ws_nested_selection" (CO.websearch_selection ws_nested);
  CO.websearch_reload ws_nested;
  pl "cfg_ws_nested_log_reload" !nlog;
  (* apply_websearch *)
  let ws_case label ?stored entries =
    let ws = CO.websearch_create ?stored () in
    CO.websearch_add ws "exa" "Exa";
    CO.websearch_add ws "brave" "Brave";
    CO.apply_websearch ws (loaded_of entries);
    show_ws label ws
  in
  let ws_extra v = [ ex "websearch" v ] in
  ws_case "cfg_ws_apply_absent" [ doc () ];
  ws_case "cfg_ws_apply_false" [ doc ~extra:(ws_extra (jb false)) () ];
  ws_case "cfg_ws_apply_true" [ doc ~extra:(ws_extra (jb true)) () ];
  ws_case "cfg_ws_apply_random"
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "random") ])) () ];
  ws_case "cfg_ws_apply_provider"
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "exa") ])) () ];
  ws_case "cfg_ws_apply_provider_case"
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "Random") ])) () ];
  ws_case "cfg_ws_apply_provider_ghost"
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "ghost") ])) () ];
  ws_case "cfg_ws_apply_provider_type"
    [ doc ~extra:(ws_extra (jobj [ ("provider", ji 123) ])) () ];
  ws_case "cfg_ws_apply_empty_obj"
    [ doc ~extra:(ws_extra (jobj [])) () ];
  ws_case "cfg_ws_apply_string"
    [ doc ~extra:(ws_extra (js "random")) () ];
  ws_case "cfg_ws_apply_null" [ doc ~extra:(ws_extra Json.Null) () ];
  ws_case "cfg_ws_apply_provider_empty"
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "") ])) () ];
  ws_case "cfg_ws_apply_dup_provider_first"
    [ doc ~extra:(ws_extra
        (jobj [ ("provider", js "exa"); ("provider", js "random") ])) () ];
  ws_case "cfg_ws_apply_latest_wins"
    [ doc ~extra:(ws_extra (jb false)) ();
      doc ~extra:(ws_extra (jobj [ ("provider", js "exa") ])) () ];
  ws_case "cfg_ws_apply_latest_absent_key"
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "exa") ])) ();
      doc () ];
  ws_case "cfg_ws_apply_latest_empty_obj_stored"
    ~stored:(fun () -> Some (CO.Provider "brave"))
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "exa") ])) ();
      doc ~extra:(ws_extra (jobj [])) () ];
  ws_case "cfg_ws_apply_integration_latest"
    [ doc ~extra:(ws_extra (jobj [ ("provider", js "exa") ])) ();
      integ ~extra:(ws_extra (jb false)) () ];
  (* apply replay on reload + manual transform ordering *)
  let ws_replay = CO.websearch_create () in
  CO.websearch_add ws_replay "exa" "Exa";
  let ws_loaded =
    loaded_of [ doc ~extra:(ws_extra (jobj [ ("provider", js "exa") ])) () ]
  in
  CO.apply_websearch ws_replay ws_loaded;
  show_sel "cfg_ws_replay_before" (CO.websearch_selection ws_replay);
  ws_loaded.CO.entries <- [ doc ~extra:(ws_extra (jb false)) () ];
  show_sel "cfg_ws_replay_stale_until_reload"
    (CO.websearch_selection ws_replay);
  CO.websearch_reload ws_replay;
  show_sel "cfg_ws_replay_after" (CO.websearch_selection ws_replay);
  let ws_manual = CO.websearch_create () in
  CO.websearch_add ws_manual "exa" "Exa";
  CO.websearch_transform ws_manual (fun editor ->
      editor.CO.selection <- Some CO.Random);
  CO.apply_websearch ws_manual
    (loaded_of [ doc ~extra:(ws_extra (jobj [])) () ]);
  show_sel "cfg_ws_manual_before_empty_apply"
    (CO.websearch_selection ws_manual);
  CO.apply_websearch ws_manual
    (loaded_of [ doc ~extra:(ws_extra (jb false)) () ]);
  show_sel "cfg_ws_manual_before_false_apply"
    (CO.websearch_selection ws_manual);
  let ws_manual2 = CO.websearch_create () in
  CO.websearch_add ws_manual2 "exa" "Exa";
  CO.apply_websearch ws_manual2
    (loaded_of
       [ doc ~extra:(ws_extra (jobj [ ("provider", js "exa") ])) () ]);
  CO.websearch_transform ws_manual2 (fun editor ->
      editor.CO.selection <- Some CO.Random);
  show_sel "cfg_ws_manual_after_apply" (CO.websearch_selection ws_manual2);
  (* --- apply_image --- *)
  let image_case label ?preset entries =
    let limits : CO.image_limits =
      match preset with
      | Some l -> l
      | None ->
          { CO.auto_resize = None; max_width = None; max_height = None;
            max_base64_bytes = None }
    in
    CO.apply_image limits (loaded_of entries);
    pob (label ^ ".auto_resize") limits.CO.auto_resize;
    poi (label ^ ".max_width") limits.CO.max_width;
    poi (label ^ ".max_height") limits.CO.max_height;
    poi (label ^ ".max_base64_bytes") limits.CO.max_base64_bytes
  in
  let media_image fields = [ ex "media" (jobj [ ("image", jobj fields) ]) ] in
  image_case "cfg_image_none" [ doc () ];
  image_case "cfg_image_all"
    [ doc ~extra:(media_image
        [ ("auto_resize", jb true); ("max_width", ji 800);
          ("max_height", ji 600); ("max_base64_bytes", ji 12345) ]) () ];
  image_case "cfg_image_field_merge"
    [ doc ~extra:(media_image [ ("max_width", ji 100);
                                 ("max_height", ji 50) ]) ();
      doc ~extra:(media_image [ ("max_width", ji 200) ]) () ];
  image_case "cfg_image_type_error_clears"
    [ doc ~extra:(media_image [ ("max_width", ji 100);
                                 ("auto_resize", jb true) ]) ();
      doc ~extra:(media_image [ ("max_width", js "x");
                                 ("auto_resize", js "yes") ]) () ];
  image_case "cfg_image_float"
    [ doc ~extra:(media_image [ ("max_width", jn "1.5");
                                 ("max_height", jn "2.0") ]) () ];
  image_case "cfg_image_no_image_key"
    [ doc ~extra:[ ex "media" (jobj [ ("video", ji 1) ]) ] () ];
  image_case "cfg_image_nonobject"
    [ doc ~extra:[ ex "media" (jobj [ ("image", js "x") ]) ] () ];
  image_case "cfg_image_media_nonobject"
    [ doc ~extra:[ ex "media" (js "x") ] () ];
  image_case "cfg_image_integ_dropped"
    [ integ ~extra:(media_image [ ("max_width", ji 100) ]) ();
      doc ~extra:(media_image [ ("max_height", ji 50) ]) () ];
  image_case "cfg_image_doc_then_integ"
    [ doc ~extra:(media_image [ ("max_width", ji 100) ]) ();
      integ ~extra:(media_image [ ("max_width", ji 200) ]) () ];
  image_case "cfg_image_two_integ"
    [ integ ~extra:(media_image [ ("max_width", ji 100) ]) ();
      integ ~extra:(media_image [ ("max_width", ji 200) ]) () ];
  image_case "cfg_image_preset_absent_kept"
    ~preset:{ CO.auto_resize = Some false; max_width = Some 1;
              max_height = Some 2; max_base64_bytes = Some 3 }
    [ doc ~extra:(media_image [ ("max_height", ji 9) ]) () ];
  image_case "cfg_image_dup_media_first"
    [ doc ~extra:[ ex "media" (jobj [ ("image", jobj [ ("max_width", ji 5) ]) ]);
                   ex "media" (jobj [ ("image", jobj [ ("max_width", ji 9) ]) ]) ]
        () ];
  image_case "cfg_image_directory_skipped"
    [ dir "/d"; doc ~extra:(media_image [ ("max_width", ji 7) ]) () ];
  (* apply_image is immediate, not an editor *)
  let img_limits : CO.image_limits =
    { CO.auto_resize = None; max_width = None; max_height = None;
      max_base64_bytes = None }
  in
  let img_loaded =
    loaded_of [ doc ~extra:(media_image [ ("max_width", ji 10) ]) () ]
  in
  CO.apply_image img_limits img_loaded;
  poi "cfg_image_immediate" img_limits.CO.max_width;
  img_loaded.CO.entries <-
    [ doc ~extra:(media_image [ ("max_width", ji 20) ]) () ];
  poi "cfg_image_no_replay" img_limits.CO.max_width;
  CO.apply_image img_limits img_loaded;
  poi "cfg_image_reapply" img_limits.CO.max_width;
  (* --- apply_compaction --- *)
  let compaction_case label ?preset entries =
    let settings : CO.compaction_settings =
      match preset with
      | Some s -> s
      | None ->
          { CO.auto = None; background = None; buffer = None; keep = None }
    in
    CO.apply_compaction settings (loaded_of entries);
    pob (label ^ ".auto") settings.CO.auto;
    pob (label ^ ".background") settings.CO.background;
    poi (label ^ ".buffer") settings.CO.buffer;
    poi (label ^ ".keep") settings.CO.keep
  in
  let comp fields = [ ex "compaction" (jobj fields) ] in
  compaction_case "cfg_comp_none" [ doc () ];
  compaction_case "cfg_comp_all"
    [ doc ~extra:(comp
        [ ("auto", jb true); ("background", jb false); ("buffer", ji 100);
          ("keep", jobj [ ("tokens", ji 5000) ]) ]) () ];
  compaction_case "cfg_comp_field_merge"
    [ doc ~extra:(comp [ ("auto", jb true); ("buffer", ji 1) ]) ();
      doc ~extra:(comp [ ("buffer", ji 2) ]) () ];
  compaction_case "cfg_comp_type_error_clears"
    [ doc ~extra:(comp [ ("auto", jb true); ("buffer", ji 1);
                          ("keep", jobj [ ("tokens", ji 5) ]) ]) ();
      doc ~extra:(comp [ ("auto", ji 1); ("buffer", js "x");
                          ("keep", jobj [ ("tokens", js "x") ]) ]) () ];
  compaction_case "cfg_comp_keep_no_tokens"
    [ doc ~extra:(comp [ ("keep", jobj [ ("tokens", ji 5) ]) ]) ();
      doc ~extra:(comp [ ("keep", jobj [ ("other", ji 1) ]) ]) () ];
  compaction_case "cfg_comp_keep_nonobject"
    [ doc ~extra:(comp [ ("keep", jobj [ ("tokens", ji 5) ]) ]) ();
      doc ~extra:(comp [ ("keep", ji 5) ]) () ];
  compaction_case "cfg_comp_nonobject"
    [ doc ~extra:[ ex "compaction" (js "x") ] () ];
  compaction_case "cfg_comp_integ_dropped"
    [ integ ~extra:(comp [ ("buffer", ji 100) ]) ();
      doc ~extra:(comp [ ("auto", jb true) ]) () ];
  compaction_case "cfg_comp_doc_then_integ"
    [ doc ~extra:(comp [ ("buffer", ji 100) ]) ();
      integ ~extra:(comp [ ("buffer", ji 200) ]) () ];
  compaction_case "cfg_comp_preset_kept"
    ~preset:{ CO.auto = Some true; background = Some true;
              buffer = Some 1; keep = Some 2 }
    [ doc ~extra:(comp [ ("background", jb false) ]) () ];
  (* --- apply_location_watcher --- *)
  let watcher_case label entries =
    let calls = ref [] in
    CO.apply_location_watcher
      (fun patterns -> calls := !calls @ [ patterns ])
      (loaded_of entries);
    pi (label ^ ".calls") (List.length !calls);
    List.iteri
      (fun i patterns -> pl (label ^ ".call" ^ string_of_int i) patterns)
      !calls
  in
  let watcher v = [ ex "watcher" v ] in
  watcher_case "cfg_watch_none" [ doc () ];
  watcher_case "cfg_watch_basic"
    [ doc ~extra:(watcher
        (jobj [ ("ignore", jarr [ js "*.log"; js "dist" ]) ])) () ];
  watcher_case "cfg_watch_filter_nonstring"
    [ doc ~extra:(watcher
        (jobj [ ("ignore",
                 jarr [ js "a"; ji 1; Json.Null; jb true; js "b";
                        jarr [ js "c" ]; jobj [] ]) ])) () ];
  watcher_case "cfg_watch_empty_array"
    [ doc ~extra:(watcher (jobj [ ("ignore", jarr []) ])) () ];
  watcher_case "cfg_watch_ignore_nonarray"
    [ doc ~extra:(watcher (jobj [ ("ignore", js "*.log") ])) () ];
  watcher_case "cfg_watch_no_ignore"
    [ doc ~extra:(watcher (jobj [ ("other", ji 1) ])) () ];
  watcher_case "cfg_watch_nonobject" [ doc ~extra:(watcher (js "x")) () ];
  watcher_case "cfg_watch_multi_entry_order"
    [ integ ~extra:(watcher (jobj [ ("ignore", jarr [ js "i1" ]) ])) ();
      doc ~extra:(watcher (jobj [ ("ignore", jarr [ js "d1" ]) ])) ();
      integ ~extra:(watcher (jobj [ ("ignore", jarr [ js "i2" ]) ])) ();
      dir "/d";
      doc () ];
  (* --- apply_worktree --- *)
  let worktree_case label ~home ~project entries =
    let calls = ref [] in
    CO.apply_worktree ~home ~project_canonical:project
      (fun resolved -> calls := !calls @ [ resolved ])
      (loaded_of entries);
    pl label !calls
  in
  let wt v = [ ex "worktree" v ] in
  let wt_dir s = wt (jobj [ ("directory", js s) ]) in
  let wt_one label directory =
    worktree_case label ~home:"/home/u" ~project:"/proj"
      [ doc ~extra:(wt_dir directory) () ]
  in
  wt_one "cfg_wt_tilde" "~/x";
  wt_one "cfg_wt_tilde_deep" "~/a/b";
  wt_one "cfg_wt_tilde_slash_only" "~/";
  wt_one "cfg_wt_tilde_alone" "~";
  wt_one "cfg_wt_tilde_name" "~x/y";
  wt_one "cfg_wt_tilde_double_slash" "~//x";
  wt_one "cfg_wt_relative" "rel/path";
  wt_one "cfg_wt_relative_dot" "./a";
  wt_one "cfg_wt_relative_dotdot" "../a";
  wt_one "cfg_wt_empty" "";
  wt_one "cfg_wt_absolute" "/abs/path";
  wt_one "cfg_wt_double_slash_abs" "//abs";
  wt_one "cfg_wt_root" "/";
  worktree_case "cfg_wt_home_empty" ~home:"" ~project:"/proj"
    [ doc ~extra:(wt_dir "~/x") () ];
  worktree_case "cfg_wt_home_trailing" ~home:"/h/" ~project:"/proj"
    [ doc ~extra:(wt_dir "~/x") () ];
  worktree_case "cfg_wt_home_root" ~home:"/" ~project:"/proj"
    [ doc ~extra:(wt_dir "~/x") () ];
  worktree_case "cfg_wt_project_empty" ~home:"/home/u" ~project:""
    [ doc ~extra:(wt_dir "a") () ];
  worktree_case "cfg_wt_project_trailing" ~home:"/home/u" ~project:"/p/"
    [ doc ~extra:(wt_dir "a") () ];
  worktree_case "cfg_wt_none" ~home:"/home/u" ~project:"/proj" [ doc () ];
  worktree_case "cfg_wt_directory_type" ~home:"/home/u" ~project:"/proj"
    [ doc ~extra:(wt (jobj [ ("directory", ji 1) ])) () ];
  worktree_case "cfg_wt_nonobject" ~home:"/home/u" ~project:"/proj"
    [ doc ~extra:(wt (js "x")) () ];
  worktree_case "cfg_wt_multi_entry_order" ~home:"/home/u" ~project:"/proj"
    [ integ ~extra:(wt_dir "~/i1") ();
      doc ~extra:(wt_dir "d1") ();
      integ ~extra:(wt_dir "/i2") ();
      dir "/d";
      doc () ];
  ()

let () = cfg_run ()
