(* Phase 269 probe: build stability / churn reload / tree RSS.
   Synthetic 20000-row shape as phase251-268. *)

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
      (Printf.sprintf "duck269-%s-%d" label (Unix.getpid ()))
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

let vm_kib field pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    String.split_on_char '\n' status
    |> List.find_map (fun line ->
           if contains line field then
             match String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "" && x <> "\t") with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

let copy_file src dst =
  let data = read_file src in
  let oc = open_out_bin dst in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let pss_kib pid =
  try
    let rollup =
      read_file (Printf.sprintf "/proc/%d/smaps_rollup" pid)
    in
    String.split_on_char '\n' rollup
    |> List.find_map (fun line ->
           if contains line "Pss:" then
             match String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "" && x <> "\t") with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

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

let bench label reps f =
  let ts =
    List.init reps (fun _ ->
        let t0 = Unix.gettimeofday () in
        ignore (f ());
        (Unix.gettimeofday () -. t0) *. 1000.0)
  in
  let med = median ts in
  Printf.printf "bench269 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
  med

let bench_alloc label reps f =
  let minor0, _, _ = Gc.counters () in
  let med = bench label reps f in
  let minor1, _, _ = Gc.counters () in
  Printf.printf "bench269 %s minor_words_per_rep=%.0f\n%!" label
    ((minor1 -. minor0) /. float_of_int reps);
  med

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase269 section present"
    (contains duck_doc "第二百六十九阶段");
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
  let dir = tmpdir "bench" in
  let duck_file = Filename.concat dir "bench.duck" in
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
  must (D.save_classified db duck_file);
  Printf.printf "bench269 base_file_bytes=%d\n%!"
    (Unix.stat duck_file).Unix.st_size;
  let phrase = "\"database cache\"" in
  let emb_file = Filename.concat dir "emb.duck" in
  copy_file duck_file emb_file;
  let edb = diec (D.load_classified emb_file) in
  (match
     Duck_fts.create_with_tokenizer edb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "emb fts create");
  must (D.save_classified edb emb_file);
  let build_ms =
    bench "fts embedded build+persist (fresh manager)" 5
      (fun () ->
        (try Unix.unlink (emb_file ^ ".ftsidx")
         with Unix.Unix_error _ -> ());
        let mgr = Duck_fts.create_manager emb_file in
        diec (Duck_fts.refresh mgr edb "t_fts"))
  in
  check "embedded build under 900ms (loose)" (build_ms < 900.0);
  let tokenizer =
    match Duck_fts.tokenizer_of_string "unicode61" with
    | Ok t -> t
    | Error e -> failwith e.D.message
  in
  let sync_fresh () =
    let idx =
      Duck_fts.empty_index ~docs_hint:n_rows
        ~postings_hint:n_rows "t_fts" "t" [ "body" ] tokenizer
    in
    idx.Duck_fts.rows_lazy <- true;
    ignore
      (diec
         (Duck_fts.sync_index_streaming ~seen_hint:n_rows idx
            edb "t" [ 1 ]));
    idx
  in
  Duck_fts.timing269_flush ();
  ignore (bench_alloc "sync fresh" 5 sync_fresh);
  Duck_fts.timing269_flush ();
  (* probe: add_doc loop over prebuilt rows (no fold /
     digest / seen / fingerprint) *)
  let rows =
    Array.init n_rows (fun i ->
        [ D.Text (key_of i); D.Text (body_of i);
          D.Int (Int64.of_int i) ])
  in
  let keys =
    Array.init n_rows (fun i ->
        Printf.sprintf "%032x#0" i)
  in
  let add_doc_loop () =
    let idx =
      Duck_fts.empty_index ~docs_hint:n_rows
        ~postings_hint:n_rows "t_fts" "t" [ "body" ] tokenizer
    in
    idx.Duck_fts.rows_lazy <- true;
    idx.Duck_fts.docs_lazy <- true;
    for i = 0 to n_rows - 1 do
      ignore (Duck_fts.add_doc idx keys.(i) i rows.(i) [ 1 ])
    done;
    idx
  in
  ignore (bench_alloc "add_doc loop prebuilt" 5 add_doc_loop);
  for _rep = 1 to 2 do
    Duck_fts.build_group_c_enabled := false;
    ignore
      (bench_alloc "add_doc loop groupC off-first" 5
         add_doc_loop);
    Duck_fts.build_group_c_enabled := true;
    ignore
      (bench_alloc "add_doc loop groupC on-second" 5
         add_doc_loop)
  done;
  Duck_fts.build_group_c_enabled := true;
  let built_idx = sync_fresh () in
  Duck_fts.timing269_flush ();
  ignore
    (bench_alloc "encode blob" 9 (fun () ->
         Duck_fts.encode_index_blob built_idx));
  Duck_fts.timing269_flush ();
  let blob_bytes pack =
    Duck_fts.sort_pack_enabled := pack;
    let blob = Duck_fts.encode_index_blob built_idx in
    Duck_fts.sort_pack_enabled := true;
    String.sub blob.Duck_fts.sb_raw blob.Duck_fts.sb_off
      blob.Duck_fts.sb_len
  in
  check "encode pack on/off blob identical (20k)"
    (blob_bytes true = blob_bytes false);
  for _rep = 1 to 3 do
    Duck_fts.sort_pack_enabled := false;
    ignore
      (bench_alloc "encode blob pack off-first" 9 (fun () ->
           Duck_fts.encode_index_blob built_idx));
    Duck_fts.sort_pack_enabled := true;
    ignore
      (bench_alloc "encode blob pack on-second" 9 (fun () ->
           Duck_fts.encode_index_blob built_idx))
  done;
  Duck_fts.sort_pack_enabled := true;
  (* first / repeat / ryw embedded,守成 *)
  let pmgr = Duck_fts.create_manager emb_file in
  ignore (diec (Duck_fts.refresh pmgr edb "t_fts"));
  let fdb = diec (D.load_classified emb_file) in
  let first_ms =
    bench "fts embedded first search (fresh manager)" 9 (fun () ->
        let mgr = Duck_fts.create_manager emb_file in
        match Duck_fts.search mgr fdb "t_fts" phrase 100 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded first under 200ms (loose)" (first_ms < 200.0);
  let repeat_ms =
    bench "fts embedded repeat search" 9 (fun () ->
        match Duck_fts.search pmgr edb "t_fts" phrase 100 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded repeat under 50ms (loose)" (repeat_ms < 50.0);
  let ryw_file = Filename.concat dir "ryw.duck" in
  copy_file emb_file ryw_file;
  copy_file (emb_file ^ ".ftsidx") (ryw_file ^ ".ftsidx");
  let rdb = diec (D.load_classified ryw_file) in
  let rmgr = Duck_fts.create_manager ryw_file in
  ignore (diec (Duck_fts.refresh rmgr rdb "t_fts"));
  let ryw_ctr = ref 0 in
  let ryw_ms =
    bench "fts embedded ryw insert+search" 9 (fun () ->
        incr ryw_ctr;
        let tok = Printf.sprintf "zzryw269x%d" !ryw_ctr in
        must
          (D.insert_classified rdb "t"
             [ D.Text ("ryw" ^ string_of_int !ryw_ctr);
               D.Text (tok ^ " body"); D.Int 1L ]);
        match Duck_fts.search rmgr rdb "t_fts" tok 10 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded ryw under 50ms (loose)" (ryw_ms < 50.0);
  Printf.printf "bench269 blob_len=%d\n%!"
    (Duck_fts.encode_index_blob built_idx).Duck_fts.sb_len;
  (* churn reload *)
  let churn_file = Filename.concat dir "churn.duck" in
  copy_file duck_file churn_file;
  let cdb = diec (D.load_classified churn_file) in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must (D.insert_classified cdb "t"
        [ D.Text (Printf.sprintf "y%08d" i);
          D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified cdb churn_file);
    for i = 0 to 1999 do
      ignore (diec (D.delete_by_key_classified cdb "t" "id"
        (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified cdb churn_file)
  done;
  D.timing268_flush ();
  D.timing269_flush ();
  let reload_ms =
    bench_alloc "reload after churn" 9 (fun () ->
        let db_re = diec (D.load_classified churn_file) in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count")
  in
  check "reload after churn under 120ms (loose)"
    (reload_ms < 120.0);
  D.timing268_flush ();
  D.timing269_flush ();
  let churn_re = diec (D.load_classified churn_file) in
  check "churn reload exact"
    (D.table_row_count churn_re "t" = n_rows
     && (match
           D.lookup_by_classified churn_re "t" "id"
             (D.Text "y00000042")
         with
         | Ok [] -> true
         | _ -> false)
     && (match
           D.lookup_by_classified churn_re "t" "id"
             (D.Text (key_of 12345))
         with
         | Ok [ [ _; D.Text b; _ ] ] -> b = body_of 12345
         | _ -> false));
  (* delegated create x5 + RSS *)
  let spawn_daemon file sock env_extra =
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
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let create_run tag env_extra =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn_daemon file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let t0 = Unix.gettimeofday () in
          let created =
            Duck_serve.call client "fts_create"
              [ "t_fts"; "t"; "body"; "unicode61" ]
          in
          let create_ms =
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let search_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Unix.sleepf 0.5;
          let hwm = vm_kib "VmHWM:" pid in
          let helpers =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_rss =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vm_kib "VmRSS:" hp) ~default:0)
              0 helpers
          in
          let helper_hwm =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vm_kib "VmHWM:" hp) ~default:0)
              0 helpers
          in
          let daemon_pss =
            Option.value (pss_kib pid) ~default:0
          in
          let helper_pss =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (pss_kib hp) ~default:0)
              0 helpers
          in
          Printf.printf
            "bench269 create-%s create_ms=%.1f daemon VmHWM=%sKiB helpers=%d helper_VmRSS=%dKiB helper_VmHWM=%dKiB tree_KiB=%d peak_tree_KiB=%d daemon_Pss=%dKiB helper_Pss=%dKiB tree_Pss=%dKiB\n%!"
            tag create_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss helper_hwm
            (Option.value hwm ~default:0 + helper_rss)
            (Option.value hwm ~default:0 + helper_hwm)
            daemon_pss helper_pss (daemon_pss + helper_pss);
          Duck_serve.close_client client;
          (created, search_ok, create_ms, file)
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, 0.0, file)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let create_runs =
    List.init 5 (fun rep ->
        create_run (Printf.sprintf "create%d" rep) [])
  in
  Printf.printf "bench269 create median_ms=%.1f reps=5\n%!"
    (median (List.map (fun (_, _, ms, _) -> ms) create_runs));
  check "fts_create delegated exact"
    (List.for_all
       (fun (created, search_ok, _, _) ->
         created = Ok [] && search_ok)
       create_runs);
  (* phase269 lion ordering: measure sealed/stream
     queueing and txn/batch/idem fts_create peak
     before deciding delegation/fairness work. *)
  let form_run tag env_extra prepare form =
    let file = Filename.concat dir (tag ^ ".duck") in
    prepare file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn_daemon file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let hwm0 =
            Option.value (vm_kib "VmHWM:" pid) ~default:0
          in
          let t0 = Unix.gettimeofday () in
          let created = form client in
          let create_ms =
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let t_search = Unix.gettimeofday () in
          let search_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          let search_ms =
            (Unix.gettimeofday () -. t_search) *. 1000.0
          in
          Unix.sleepf 0.3;
          let hwm1 =
            Option.value (vm_kib "VmHWM:" pid) ~default:0
          in
          let helpers =
            pids_matching "fts-serve"
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_hwm =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vm_kib "VmHWM:" hp) ~default:0)
              0 helpers
          in
          List.iter
            (fun hp ->
              Printf.printf
                "bench269 form-%s helper pid=%d VmHWM=%dKiB VmRSS=%dKiB Pss=%dKiB cmd=%s\n%!"
                tag hp
                (Option.value (vm_kib "VmHWM:" hp) ~default:0)
                (Option.value (vm_kib "VmRSS:" hp) ~default:0)
                (Option.value (pss_kib hp) ~default:0)
                (try
                   read_file
                     (Printf.sprintf "/proc/%d/cmdline" hp)
                   |> String.map (fun c ->
                          if c = '\000' then ' ' else c)
                 with Sys_error _ -> "?"))
            helpers;
          Printf.printf
            "bench269 form-%s ms=%.1f search_ms=%.1f daemon_VmHWM %d->%dKiB helpers=%d helper_VmHWM=%dKiB daemon_Pss=%dKiB\n%!"
            tag create_ms search_ms hwm0 hwm1
            (List.length helpers) helper_hwm
            (Option.value (pss_kib pid) ~default:0);
          Duck_serve.close_client client;
          (created, search_ok, create_ms)
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, 0.0)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let plain_prepare file = copy_file duck_file file in
  let sealed_prepare file =
    let plain = file ^ ".plain" in
    copy_file duck_file plain;
    (match
       Duck_sealed.seal_file ~mode:Duck_sealed.Machine
         ~passphrase:None
         ~machine_id:(Some "synthetic-machine-269") plain file
     with
     | Ok () -> ()
     | Error e -> failwith e.D.message);
    Unix.unlink plain
  in
  let forms =
    [ ("txn", [], plain_prepare,
       fun client ->
         ignore (Duck_serve.call client "begin" []);
         let r =
           Duck_serve.call client "fts_create"
             [ "t_fts"; "t"; "body"; "unicode61" ]
         in
         ignore (Duck_serve.call client "commit" []);
         r);
      ("batch", [], plain_prepare,
       fun client ->
         match
           Duck_serve.call client "batch"
             [ "1"; "fts_create"; "4"; "t_fts"; "t"; "body";
               "unicode61" ]
         with
         | Ok _ -> Ok []
         | Error _ as e -> e);
      ("idem", [], plain_prepare,
       fun client ->
         Duck_serve.call client "idem"
           [ "k269"; "fts_create"; "t_fts"; "t"; "body";
             "unicode61" ]);
      ("sealed",
       [ "OPENCODE_DUCK_SEALED_MODE=machine";
         "DUCK_MACHINE_ID=synthetic-machine-269" ],
       sealed_prepare,
       fun client ->
         Duck_serve.call client "fts_create"
           [ "t_fts"; "t"; "body"; "unicode61" ]) ]
  in
  List.iter
    (fun (tag, env, prepare, form) ->
      let runs =
        List.init 3 (fun rep ->
            form_run
              (Printf.sprintf "%s%d" tag rep)
              env prepare form)
      in
      Printf.printf "bench269 form-%s median_ms=%.1f reps=3\n%!"
        tag
        (median (List.map (fun (_, _, ms) -> ms) runs));
      check
        (Printf.sprintf "form-%s create+search exact" tag)
        (List.for_all
           (fun (created, search_ok, _) ->
             created = Ok [] && search_ok)
           runs))
    forms;
  (* sealed delegated create survives daemon
     kill -9 + restart (registry acked in the
     sealed file, sidecar in the old session dir
     gone with it; helper rebuilds on the new
     work file) *)
  let sealed_file = Filename.concat dir "sealed-restart.duck" in
  sealed_prepare sealed_file;
  let sealed_env =
    [ "OPENCODE_DUCK_SEALED_MODE=machine";
      "DUCK_MACHINE_ID=synthetic-machine-269";
      "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
  in
  let sealed_round tag create =
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid = spawn_daemon sealed_file sock sealed_env in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some sealed_file) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let created =
            if create then
              Duck_serve.call client "fts_create"
                [ "t_fts"; "t"; "body"; "unicode61" ]
            else Ok []
          in
          let search_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Duck_serve.close_client client;
          (created, search_ok)
      | _ -> (Error (D.classified D.Other_error "connect"), false)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let c1, s1 = sealed_round "sealed-r1" true in
  check "sealed delegated create exact" (c1 = Ok [] && s1);
  Unix.sleepf 0.5;
  let _c2, s2 = sealed_round "sealed-r2" false in
  check "sealed create searchable after kill-9 restart" s2;
  (* stream queueing: slow reader holding the read
     lock vs a writer; draining stream vs a writer *)
  let stream_run tag env_extra drain =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file emb_file file;
    copy_file (emb_file ^ ".ftsidx") (file ^ ".ftsidx");
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn_daemon file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
    Unix.setsockopt_int fd Unix.SO_RCVBUF 4096;
    Unix.connect fd (Unix.ADDR_UNIX sock);
    Duck_serve.write_frame fd [ "0"; "hello"; "1" ];
    ignore (Duck_serve.read_frame fd);
    Duck_serve.write_frame fd [ "1"; "row_list_stream"; "t" ];
    Unix.sleepf 0.3;
    let writer_pid =
      match Unix.fork () with
      | 0 ->
          let t0 = Unix.gettimeofday () in
          (match Duck_serve.connect_tagged sock (Some file) with
           | Duck_serve.Connected c ->
               ignore
                 (Duck_serve.call c "row_put"
                    [ "t"; "Tstream269"; "Tstream body"; "I1" ]);
               let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
               let oc =
                 open_out
                   (Filename.concat dir (tag ^ "-writer.txt"))
               in
               Printf.fprintf oc "%.1f\n" ms;
               close_out oc;
               Duck_serve.close_client c;
               exit 0
           | _ -> exit 2)
      | p -> p
    in
    Unix.sleepf 1.0;
    let blocked =
      match Unix.waitpid [ Unix.WNOHANG ] writer_pid with
      | 0, _ -> true
      | _ -> false
      | exception Unix.Unix_error _ -> false
    in
    Printf.printf
      "bench269 stream-%s writer_blocked_after_1s=%b\n%!" tag
      blocked;
    if drain then begin
      let deadline = Unix.gettimeofday () +. 10.0 in
      let rec drain_loop () =
        if Unix.gettimeofday () > deadline then ()
        else
          match Unix.select [ fd ] [] [] 0.5 with
          | [], _, _ -> drain_loop ()
          | _ -> (
              match Duck_serve.read_frame fd with
              | Ok (Some (_ :: "ok" :: _)) -> ()
              | Ok (Some _) -> drain_loop ()
              | _ -> ())
      in
      drain_loop ()
    end;
    Unix.close fd;
    let writer_ms =
      if blocked then begin
        ignore (Unix.waitpid [] writer_pid);
        try
          float_of_string
            (String.trim
               (read_file
                  (Filename.concat dir (tag ^ "-writer.txt"))))
        with _ -> -1.0
      end
      else
        try
          float_of_string
            (String.trim
               (read_file
                  (Filename.concat dir (tag ^ "-writer.txt"))))
        with _ -> -1.0
    in
    Printf.printf "bench269 stream-%s writer_ms=%.1f\n%!" tag
      writer_ms;
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    (blocked, writer_ms)
  in
  (* phase 278: large streams spool by default and
     no longer stall writers (test_duck_phase278);
     pin the direct arm here to keep measuring the
     timeout-off stall this phase documented *)
  let slow_blocked, _slow_ms =
    stream_run "slow-off"
      [ "OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS=0";
        "OPENCODE_DUCK_STREAM_SPOOL=off";
        (* phase 280: list snapshot spool also off,
           else the stream bypasses the lock entirely *)
        "OPENCODE_DUCK_LIST_SNAP=off" ]
      true
  in
  check "slow stream stalls writer (timeout+spool off, measured)"
    slow_blocked;
  let _fast_blocked, fast_ms =
    stream_run "slow-on"
      [ "OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS=300" ] false
  in
  check "stream send timeout releases writer"
    (fast_ms > 0.0 && fast_ms < 1500.0);
  (* mixed守成 + checkpoint tail in writer max *)
  let mixed_run rep =
    let mfile =
      Filename.concat dir (Printf.sprintf "mixed-%d.duck" rep)
    in
    copy_file emb_file mfile;
    copy_file (emb_file ^ ".ftsidx") (mfile ^ ".ftsidx");
    let msock =
      Filename.concat dir (Printf.sprintf "mixed-%d.sock" rep)
    in
    let mpid =
      spawn_daemon mfile msock
        [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists msock));
    let result =
      match Duck_serve.connect_tagged msock (Some mfile) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let lat_file w =
            Filename.concat dir
              (Printf.sprintf "lat269-%d-%d.txt" rep w)
          in
          let fork_clients n f =
            let pids =
              List.init n (fun w ->
                  match Unix.fork () with
                  | 0 ->
                      (match
                         Duck_serve.connect_tagged msock
                           (Some mfile)
                       with
                       | Duck_serve.Connected c ->
                           let ok = f w c in
                           Duck_serve.close_client c;
                           exit (if ok then 0 else 1)
                       | _ -> exit 2)
                  | pid -> pid)
            in
            List.for_all
              (fun pid ->
                match Unix.waitpid [] pid with
                | _, Unix.WEXITED 0 -> true
                | _ -> false)
              pids
          in
          let ok_m =
            fork_clients 6 (fun w c ->
                let ok = ref true in
                let lats = ref [] in
                if w < 4 then begin
                  for i = 0 to 199 do
                    let t0 = Unix.gettimeofday () in
                    (match
                       Duck_serve.call c "row_get"
                         [ "t"; "1"; "id";
                           "T"
                           ^ key_of ((w * 200 + i) * 37 mod 10000) ]
                     with
                     | Ok _ -> ()
                     | Error _ -> ok := false);
                    lats :=
                      (Unix.gettimeofday () -. t0) *. 1000.0
                      :: !lats
                  done
                end
                else begin
                  for i = 0 to 49 do
                    let t0 = Unix.gettimeofday () in
                    (match
                       Duck_serve.call c "row_put"
                         [ "t";
                           "T"
                           ^ Printf.sprintf "m269-%d-%d-%d" rep
                               (w - 4) i;
                           "Tconcurrent write body";
                           "I" ^ string_of_int i ]
                     with
                     | Ok _ -> ()
                     | Error _ -> ok := false);
                    lats :=
                      (Unix.gettimeofday () -. t0) *. 1000.0
                      :: !lats
                  done
                end;
                let oc = open_out (lat_file w) in
                List.iter
                  (fun ms -> Printf.fprintf oc "%.3f\n" ms)
                  !lats;
                close_out oc;
                !ok)
          in
          let read_lats ws =
            let all = ref [] in
            List.iter
              (fun w ->
                try
                  let ic = open_in (lat_file w) in
                  (try
                     while true do
                       all :=
                         float_of_string (input_line ic) :: !all
                     done
                   with End_of_file -> close_in ic)
                with Sys_error _ -> ())
              ws;
            let a = Array.of_list (List.sort compare !all) in
            let pct q =
              if Array.length a = 0 then 0.
              else
                a.(min (Array.length a - 1)
                     (int_of_float
                        (q *. float_of_int (Array.length a))))
            in
            (Array.length a, pct 0.5, pct 0.95, pct 1.0)
          in
          let n_m, m50, m95, mmax = read_lats [ 0; 1; 2; 3 ] in
          let _n_w, mw50, mw95, mwmax = read_lats [ 4; 5 ] in
          Printf.printf
            "bench269 mixed rep%d reader n=%d p50_ms=%.3f p95_ms=%.3f max_ms=%.3f writer p50_ms=%.3f p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
            rep n_m m50 m95 mmax mw50 mw95 mwmax ok_m;
          (match Duck_serve.call client "commit_stats" [] with
           | Ok fields ->
               Printf.printf "bench269 commit_stats rep%d %s\n%!"
                 rep (String.concat " " fields)
           | Error _ -> ());
          Duck_serve.close_client client;
          (ok_m, n_m, m95, mwmax)
      | _ -> (false, 0, 0.0, 0.0)
    in
    Unix.kill mpid Sys.sigkill;
    ignore (Unix.waitpid [] mpid);
    result
  in
  List.iter
    (fun rep ->
      let ok_m, n_m, m95, mwmax = mixed_run rep in
      check
        (Printf.sprintf "mixed rep%d acked" rep)
        (ok_m && n_m = 800);
      check
        (Printf.sprintf "mixed rep%d reader p95 under 25ms" rep)
        (m95 < 25.0);
      check
        (Printf.sprintf "mixed rep%d writer max under 600ms" rep)
        (mwmax < 600.0))
    [ 0; 1; 2 ];
  Printf.printf "phase269 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
