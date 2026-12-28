(* Phase 272 probe: ensure-sync internal split (fsync/checkpoint/write/delegation), sync/build overlap, incremental segment write, fsync merge; hot peak duration/composition; packed repeat bounded cache. Synthetic 20000-row shape as phase251-271. *)
open Ocaml_opencode_lib
module D = Duck_db

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck272-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
  |> List.map (fun dir ->
         if Filename.is_relative dir then
           Filename.concat (Sys.getcwd ()) dir
         else dir)
  |> List.find_map (fun dir -> up dir 8)

let must = function Ok () -> () | Error e -> failwith e.D.message
let diec = function Ok x -> x | Error e -> failwith e.D.message

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

let wait_until ?(timeout_s = 6.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin Unix.sleepf 0.05; go () end
  in go ()

let copy_file src dst =
  let data = read_file src in
  let oc = open_out_bin dst in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let kib_field lines field =
  List.find_map
    (fun line ->
      if
        String.length line > String.length field
        && String.sub line 0 (String.length field) = field
      then
        match
          String.split_on_char ' ' line
          |> List.filter (fun x -> x <> "" && x <> "\t")
        with
        | _ :: n :: _ -> int_of_string_opt (String.trim n)
        | _ -> None
      else None)
    lines
  |> Option.value ~default:0

type split = {
  pss : int;
  anonymous : int;
  shared_clean : int;
  private_dirty : int;
  hwm : int;
}

let split_of pid =
  try
    let rollup =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/smaps_rollup" pid))
    in
    let status =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/status" pid))
    in
    { pss = kib_field rollup "Pss:";
      anonymous = kib_field rollup "Anonymous:";
      shared_clean = kib_field rollup "Shared_Clean:";
      private_dirty = kib_field rollup "Private_Dirty:";
      hwm = kib_field status "VmHWM:" }
  with Sys_error _ ->
    { pss = 0; anonymous = 0; shared_clean = 0;
      private_dirty = 0; hwm = 0 }

let print_split label pid =
  let s = split_of pid in
  Printf.printf
    "split272 %s pid=%d Pss=%dKiB Anonymous=%d \
     Shared_Clean=%d Private_Dirty=%d VmHWM=%d\n%!"
    label pid s.pss s.anonymous s.shared_clean
    s.private_dirty s.hwm;
  s

let pids_matching needle =
  let proc = Unix.opendir "/proc" in
  Fun.protect ~finally:(fun () -> Unix.closedir proc) (fun () ->
      let acc = ref [] in
      (try
         while true do
           let name = Unix.readdir proc in
           match int_of_string_opt name with
           | Some pid when pid <> Unix.getpid () -> (
               try
                 let cmd =
                   read_file
                     (Printf.sprintf "/proc/%d/cmdline" pid)
                 in
                 if contains cmd needle then acc := pid :: !acc
               with Sys_error _ -> ())
           | _ -> ()
         done
       with End_of_file -> ());
      !acc)

let n_rows = 20000

let body_of i =
  let words =
    [| "database"; "migration"; "compiler"; "cache"; "session";
       "message"; "turn"; "storage"; "index"; "query" |]
  in
  let buf = Buffer.create 192 in
  for k = 0 to 23 do
    Buffer.add_string buf words.((i + k * 3) mod 10);
    Buffer.add_char buf ' '
  done;
  Buffer.add_string buf (Printf.sprintf "row%d" i);
  Buffer.contents buf

let key_of i = Printf.sprintf "k%08d" i

let loadavg () =
  try String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"


let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID";
      "OPENCODE_DUCK_FTS_PACKED";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES";
      "OPENCODE_DUCK_FTS_DEMOTE";
      "OPENCODE_DUCK_FTS_BUILD_OVERLAP" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase272 section present"
    (contains duck_doc "第二百七十二阶段");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
  check "docs no full surpass claim"
    (contains duck_doc "不声称全面超越");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3 && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);
  Printf.printf "bench272 loadavg_start %s\n%!" (loadavg ());
  let dir = tmpdir "bench" in
  let duck_file = Filename.concat dir "bench.duck" in
  let noreg_file = Filename.concat dir "noreg.duck" in
  let make_file path with_registry =
    let db = D.open_db () in
    must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
    (match D.create_index db "t" "id" with
     | Ok () -> ()
     | Error e -> failwith e);
    for i = 0 to n_rows - 1 do
      must
        (D.insert_classified db "t"
           [ D.Text (key_of i); D.Text (body_of i);
             D.Int (Int64.of_int i) ])
    done;
    if with_registry then
      (match
         Duck_fts.create_with_tokenizer db "t_fts" "t" "body"
           "unicode61"
       with
       | Ok true -> ()
       | _ -> failwith "registry create");
    must (D.save_classified db path)
  in
  make_file duck_file true;
  make_file noreg_file false;
  let phrase = "\"database cache\"" in
  Printf.printf "bench272 db_file_bytes=%d\n%!"
    (Unix.stat duck_file).Unix.st_size;
  (* embedded refresh (helper-shaped manager):
     2 warmup + 5 measured, fresh copy each *)
  let emb_run rep =
    let file =
      Filename.concat dir (Printf.sprintf "emb%d.duck" rep)
    in
    copy_file duck_file file;
    let t_load = Unix.gettimeofday () in
    let edb = diec (D.load_classified file) in
    let load_ms = (Unix.gettimeofday () -. t_load) *. 1000.0 in
    let emgr = Duck_fts.create_manager file in
    emgr.Duck_fts.drop_doc_rows <- true;
    let alloc0 = Gc.allocated_bytes () in
    let t0 = Unix.gettimeofday () in
    must (Duck_fts.refresh emgr edb "t_fts");
    let build_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let alloc_mb =
      (Gc.allocated_bytes () -. alloc0) /. 1048576.0
    in
    Duck_fts.timing269_flush ();
    let hits =
      match
        Duck_fts.search_weighted emgr edb "t_fts" phrase 100 []
      with
      | Ok (_, hits) -> List.length hits
      | Error e -> failwith e.D.message
    in
    let sidecar_bytes =
      try (Unix.stat (file ^ ".ftsidx")).Unix.st_size
      with Unix.Unix_error _ -> 0
    in
    Printf.printf
      "bench272 emb%d load_ms=%.1f build_refresh_ms=%.1f \
       alloc_MiB=%.1f hits=%d sidecar_bytes=%d\n%!"
      rep load_ms build_ms alloc_mb hits sidecar_bytes;
    (build_ms, hits)
  in
  let emb_warm = List.init 2 (fun rep -> emb_run (100 + rep)) in
  let emb_runs = List.init 5 emb_run in
  let emb_median = median (List.map fst emb_runs) in
  Printf.printf
    "bench272 embedded build_median_ms=%.1f loadavg %s\n%!"
    emb_median (loadavg ());
  check "embedded build exact"
    (List.for_all (fun (_, h) -> h = 100) (emb_warm @ emb_runs));
  check "embedded build median under 220ms budget"
    (emb_median < 220.0);
  (* ---- differential: C resolve/tail on/off,
     preencode trust patch, packed hot cache ---- *)
  let small_file tag rows =
    let file = Filename.concat dir (tag ^ ".duck") in
    let sdb = D.open_db () in
    must (D.create_table_classified sdb "t" [ "id"; "body"; "n" ]);
    List.iteri
      (fun i body ->
        must
          (D.insert_classified sdb "t"
             [ D.Text (key_of i); D.Text body;
               D.Int (Int64.of_int i) ]))
      rows;
    (match
       Duck_fts.create_with_tokenizer sdb "t_fts" "t" "body"
         "unicode61"
     with
     | Ok true -> ()
     | _ -> failwith "small registry");
    must (D.save_classified sdb file);
    file
  in
  let small_rows =
    [ "Database CACHE database cache Row1";
      "cache session CACHE message";
      "Ünïcode database wörld cache";
      "row1 row1 row1 database";
      "";
      "DATABASE";
      String.concat " " (List.init 200 (fun i ->
        Printf.sprintf "tok%d database" (i mod 37))) ]
  in
  let search_all mgr sdb =
    List.map
      (fun (q, w) ->
        match
          Duck_fts.search_weighted mgr sdb "t_fts" q 100 w
        with
        | Ok (_, hits) ->
            List.map
              (fun (score, row) ->
                (score,
                 match row with D.Text id :: _ -> id | _ -> "?"))
              hits
        | Error e -> failwith e.D.message)
      [ ("database", []); ("\"database cache\"", []);
        ("cache", [ 2.5 ]); ("datab*", []); ("row1", []);
        ("tok7", []); ("nosuchtoken", []) ]
  in
  let build_small tag c_on =
    let file = small_file tag small_rows in
    let sdb = diec (D.load_classified file) in
    let mgr = Duck_fts.create_manager file in
    mgr.Duck_fts.drop_doc_rows <- true;
    Duck_fts.build_resolve_c_enabled := c_on;
    Duck_fts.build_tail_c_enabled := c_on;
    must (Duck_fts.refresh mgr sdb "t_fts");
    Duck_fts.build_resolve_c_enabled := true;
    Duck_fts.build_tail_c_enabled := true;
    (file, sdb, mgr, search_all mgr sdb)
  in
  let _, _, _, small_on = build_small "small-on" true in
  let _, _, _, small_off = build_small "small-off" false in
  check "C resolve/tail differential exact (upper/fallback/dup)"
    (small_on = small_off);
  (* preencode: explicit build (persist suppressed,
     blob pre-encoded) + deferred refresh must land
     a sidecar the packed form trusts, exact vs a
     plain refresh *)
  let pre_file = Filename.concat dir "pre.duck" in
  copy_file noreg_file pre_file;
  let pdb = diec (D.load_classified pre_file) in
  let pmgr = Duck_fts.create_manager pre_file in
  pmgr.Duck_fts.drop_doc_rows <- true;
  must
    (Duck_fts.build_explicit pmgr pdb "t_fts" "t" "body"
       "unicode61");
  check "preencode: no sidecar before deferred refresh"
    (not (Sys.file_exists (pre_file ^ ".ftsidx")));
  (* registry commit lands (append + fsync in the
     daemon shape), helper reloads, deferred
     refresh patches trust and persists *)
  (match
     Duck_fts.create_with_tokenizer pdb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "pre registry");
  must (D.save_classified pdb pre_file);
  let pdb = diec (D.load_classified pre_file) in
  must (Duck_fts.refresh_deferred pmgr pdb "t_fts");
  check "preencode: sidecar landed after deferred refresh"
    (Sys.file_exists (pre_file ^ ".ftsidx"));
  let pre_hits = search_all pmgr pdb in
  check "preencode: demote to packed (trust patched)"
    (Duck_fts.demote_materialized pmgr
     && Duck_fts.has_packed pmgr);
  let packed_hits = search_all pmgr pdb in
  check "packed hot-cache differential exact vs materialized"
    (packed_hits = pre_hits);
  let packed_repeat = search_all pmgr pdb in
  check "packed hot-cache repeat exact" (packed_repeat = pre_hits);
  Unix.putenv "OPENCODE_DUCK_FTS_PACKED_HOT" "off";
  let packed_nohot = search_all pmgr pdb in
  Unix.putenv "OPENCODE_DUCK_FTS_PACKED_HOT" "";
  check "packed hot off differential exact"
    (packed_nohot = pre_hits);
  Unix.putenv "OPENCODE_DUCK_FTS_PRECODE" "off";
  let pre2_file = Filename.concat dir "pre2.duck" in
  copy_file noreg_file pre2_file;
  let pdb2 = diec (D.load_classified pre2_file) in
  let pmgr2 = Duck_fts.create_manager pre2_file in
  pmgr2.Duck_fts.drop_doc_rows <- true;
  must
    (Duck_fts.build_explicit pmgr2 pdb2 "t_fts" "t" "body"
       "unicode61");
  (match
     Duck_fts.create_with_tokenizer pdb2 "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "pre2 registry");
  must (D.save_classified pdb2 pre2_file);
  let pdb2 = diec (D.load_classified pre2_file) in
  must (Duck_fts.refresh_deferred pmgr2 pdb2 "t_fts");
  Unix.putenv "OPENCODE_DUCK_FTS_PRECODE" "";
  check "preencode off fallback exact"
    (search_all pmgr2 pdb2 = pre_hits
     && Duck_fts.demote_materialized pmgr2
     && Duck_fts.has_packed pmgr2);
  (* embedded A/B interleaved: C resolve/tail *)
  let ab_run c_on rep =
    Duck_fts.build_resolve_c_enabled := c_on;
    Duck_fts.build_tail_c_enabled := c_on;
    Gc.compact ();
    let ms, hits = emb_run (200 + rep) in
    Duck_fts.build_resolve_c_enabled := true;
    Duck_fts.build_tail_c_enabled := true;
    (ms, hits)
  in
  let ab_pairs =
    List.init 5 (fun rep ->
        if rep mod 2 = 0 then
          let on = ab_run true (rep * 2) in
          let off = ab_run false ((rep * 2) + 1) in
          (on, off)
        else
          let off = ab_run false ((rep * 2) + 1) in
          let on = ab_run true (rep * 2) in
          (on, off))
  in
  let ab_on = median (List.map (fun ((ms, _), _) -> ms) ab_pairs) in
  let ab_off =
    median (List.map (fun (_, (ms, _)) -> ms) ab_pairs)
  in
  Printf.printf
    "bench272 embedded C-resolve-tail on_median_ms=%.1f      off_median_ms=%.1f loadavg %s\n%!"
    ab_on ab_off (loadavg ());
  check "embedded A/B exact"
    (List.for_all
       (fun ((_, h1), (_, h2)) -> h1 = 100 && h2 = 100)
       ab_pairs);
  (* daemon delegated create, default policy:
     2 warmup + 5 measured *)
  let spawn exe file sock env_extra =
    let overridden =
      List.map
        (fun kv ->
          match String.index_opt kv '=' with
          | Some i -> String.sub kv 0 (i + 1)
          | None -> kv)
        env_extra
    in
    let env =
      Array.append
        (Unix.environment ()
         |> Array.to_list
         |> List.filter (fun kv ->
                not
                  (List.exists
                     (fun prefix ->
                       String.length kv >= String.length prefix
                       && String.sub kv 0 (String.length prefix)
                          = prefix)
                     overridden))
         |> Array.of_list)
        (Array.of_list env_extra)
    in
    Unix.create_process_env exe
      [| exe; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let helpers_of file daemon_pid =
    pids_matching file
    |> List.filter (fun hp -> hp <> daemon_pid)
  in
  let tree_pss label file pid =
    let d = print_split (label ^ "-daemon") pid in
    let helpers = helpers_of file pid in
    let h =
      List.fold_left
        (fun acc hp ->
          acc + (print_split (label ^ "-helper") hp).pss)
        0 helpers
    in
    let hwm =
      List.fold_left
        (fun acc hp -> max acc (split_of hp).hwm) 0 helpers
    in
    (d.pss + h, hwm)
  in
  let create_run ?(env_extra = []) ?(base = duck_file) tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file base file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let stats () =
            match Duck_serve.call client "commit_stats" [] with
            | Ok fields -> String.concat "/" fields
            | Error _ -> "?"
          in
          let stats0 = stats () in
          let t0 = Unix.gettimeofday () in
          let created =
            Duck_serve.call client "fts_create"
              [ "t_fts"; "t"; "body"; "unicode61" ]
          in
          let create_ms =
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let stats1 = stats () in
          let search () =
            let t = Unix.gettimeofday () in
            let ok =
              match
                Duck_serve.call client "fts_search"
                  [ "t_fts"; phrase; "100" ]
              with
              | Ok (n :: _) -> n = "100"
              | _ -> false
            in
            ((Unix.gettimeofday () -. t) *. 1000.0, ok)
          in
          let search1_ms, ok1 = search () in
          let burst_ms, okb = search () in
          let tree_hot, helper_hwm =
            tree_pss (tag ^ "-hot") file pid
          in
          Unix.sleepf 1.2;
          let tree_steady, _ =
            tree_pss (tag ^ "-steady") file pid
          in
          let search2_ms, ok2 = search () in
          let repeats =
            List.init 5 (fun _ -> search ())
          in
          let repeat_ms =
            median (List.map fst repeats)
          in
          let ok3 =
            List.for_all snd repeats
          in
          let tree_after, _ =
            tree_pss (tag ^ "-after") file pid
          in
          Printf.printf
            "bench272 %s create_ms=%.1f search1_ms=%.1f \
             burst_ms=%.1f search2_ms=%.1f repeat_ms=%.1f \
             tree_hot_Pss=%dKiB tree_steady_Pss=%dKiB \
             tree_after_Pss=%dKiB helper_VmHWM=%dKiB \
             commit_stats %s -> %s\n%!"
            tag create_ms search1_ms burst_ms search2_ms
            repeat_ms tree_hot tree_steady tree_after
            helper_hwm stats0 stats1;
          Duck_serve.close_client client;
          ( created, ok1 && okb && ok2 && ok3, create_ms,
            search2_ms, repeat_ms, float_of_int tree_hot,
            float_of_int tree_steady,
            float_of_int tree_after, burst_ms,
            float_of_int helper_hwm )
      | _ ->
          ( Error (D.classified D.Other_error "connect"), false,
            0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 )
    in
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of file pid);
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let policy ?base name env_extra =
    Printf.printf "bench272 policy %s loadavg %s\n%!" name
      (loadavg ());
    let warmups =
      List.init 2 (fun rep ->
          create_run ~env_extra ?base
            (Printf.sprintf "%s-warm%d" name rep))
    in
    let runs =
      List.init 5 (fun rep ->
          create_run ~env_extra ?base
            (Printf.sprintf "%s-create%d" name rep))
    in
    let med f = median (List.map f runs) in
    Printf.printf
      "bench272 policy %s create_median_ms=%.1f \
       burst_median_ms=%.1f search2_median_ms=%.1f \
       repeat_median_ms=%.1f \
       tree_hot_median_KiB=%.0f tree_steady_median_KiB=%.0f \
       tree_after_median_KiB=%.0f helper_hwm_median_KiB=%.0f \
       loadavg %s\n%!"
      name
      (med (fun (_, _, ms, _, _, _, _, _, _, _) -> ms))
      (med (fun (_, _, _, _, _, _, _, _, ms, _) -> ms))
      (med (fun (_, _, _, ms, _, _, _, _, _, _) -> ms))
      (med (fun (_, _, _, _, ms, _, _, _, _, _) -> ms))
      (med (fun (_, _, _, _, _, p, _, _, _, _) -> p))
      (med (fun (_, _, _, _, _, _, p, _, _, _) -> p))
      (med (fun (_, _, _, _, _, _, _, p, _, _) -> p))
      (med (fun (_, _, _, _, _, _, _, _, _, h) -> h))
      (loadavg ());
    check
      (Printf.sprintf "policy %s create+search exact" name)
      (List.for_all
         (fun (c, s, _, _, _, _, _, _, _, _) ->
           c = Ok [] && s)
         (warmups @ runs));
    runs
  in
  let runs_default = policy "default" [] in
  let med_of runs f = median (List.map f runs) in
  check "create median under 240ms budget"
    (med_of runs_default (fun (_, _, ms, _, _, _, _, _, _, _) -> ms)
     < 240.0);
  check "steady tree under 16MiB budget"
    (med_of runs_default (fun (_, _, _, _, _, _, p, _, _, _) -> p)
     < 16384.0);
  check "packed repeat median under 20ms budget"
    (med_of runs_default (fun (_, _, _, _, ms, _, _, _, _, _) -> ms)
     < 20.0);
  (* overlap off A/B: same shape, 1 warmup + 3 *)
  let runs_nooverlap =
    policy "nooverlap"
      [ "OPENCODE_DUCK_FTS_BUILD_OVERLAP=off" ]
  in
  ignore runs_nooverlap;
  (* true-new index: no registry row in the base
     file, so create pays the registry commit
     fsync (overlapped with the helper build) *)
  let runs_new = policy ~base:noreg_file "newidx" [] in
  check "newidx create median under 260ms budget"
    (med_of runs_new (fun (_, _, ms, _, _, _, _, _, _, _) -> ms)
     < 260.0);
  let runs_new_nooverlap =
    policy ~base:noreg_file "newidx-nooverlap"
      [ "OPENCODE_DUCK_FTS_BUILD_OVERLAP=off" ]
  in
  ignore runs_new_nooverlap;
  (* hot-peak duration: poll tree Pss after
     create + first search until it falls to the
     steady band (idle demote), 100ms slices *)
  let dur_file = Filename.concat dir "dur.duck" in
  copy_file duck_file dur_file;
  let dur_sock = Filename.concat dir "dur.sock" in
  let dur_pid =
    spawn duck dur_file dur_sock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dur_sock));
  (match Duck_serve.connect_tagged dur_sock (Some dur_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       ignore
         (Duck_serve.call client "fts_create"
            [ "t_fts"; "t"; "body"; "unicode61" ]);
       ignore
         (Duck_serve.call client "fts_search"
            [ "t_fts"; phrase; "100" ]);
       let t_hot = Unix.gettimeofday () in
       let rec poll k =
         let tree, hwm = tree_pss "dur" dur_file dur_pid in
         Printf.printf
           "bench272 hot-duration t=%.1fs tree_Pss=%dKiB             helper_VmHWM=%dKiB\n%!"
           (Unix.gettimeofday () -. t_hot) tree hwm;
         if tree < 16384 || k >= 30 then tree
         else begin
           Unix.sleepf 0.1;
           poll (k + 1)
         end
       in
       let settled = poll 0 in
       check "hot peak settles under 16MiB within 3s idle"
         (settled < 16384);
       Duck_serve.close_client client
   | _ -> check "hot-duration connect" false);
  List.iter
    (fun hp ->
      try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
    (helpers_of dur_file dur_pid);
  Unix.kill dur_pid Sys.sigkill;
  ignore (Unix.waitpid [] dur_pid);
  (* kill-9 durability *)
  let kfile = Filename.concat dir "kill9.duck" in
  copy_file duck_file kfile;
  let kill9_round tag create =
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck kfile sock
        [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some kfile) with
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          let created =
            if create then
              Duck_serve.call c "fts_create"
                [ "t_fts"; "t"; "body"; "unicode61" ]
            else Ok []
          in
          let ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Duck_serve.close_client c;
          (created, ok)
      | _ -> (Error (D.classified D.Other_error "c"), false)
    in
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of kfile pid);
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let kc, ks = kill9_round "kill9-r1" true in
  check "create+search exact (kill9 r1)" (kc = Ok [] && ks);
  let _kc2, ks2 = kill9_round "kill9-r2" false in
  check "searchable after kill-9 restart" ks2;
  Printf.printf "bench272 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase272 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
