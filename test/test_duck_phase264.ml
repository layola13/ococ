(* Phase 264 probe/bench: build + reload/attached.
   Synthetic 20000-row shape as phase251-263. *)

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
      (Printf.sprintf "duck264-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench264 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
  med

let bench_alloc label reps f =
  let minor0, _, _ = Gc.counters () in
  let med = bench label reps f in
  let minor1, _, _ = Gc.counters () in
  Printf.printf "bench264 %s minor_words_per_rep=%.0f\n%!" label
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
  check "docs phase264 section present"
    (contains duck_doc "第二百六十四阶段");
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
  (* lane128 digest shape *)
  check "lane128 length/deterministic/distinct"
    (String.length (D.lane128_sub "abc" 0 3) = 16
     && D.lane128_sub "abc" 0 3 = D.lane128_sub "xabc" 1 3
     && D.lane128_sub "abc" 0 3 <> D.lane128_sub "abd" 0 3
     && D.lane128_sub "" 0 0 <> D.lane128_sub "a" 0 1);
  check "row_key_base lane128 framing exact"
    (let expect framing =
       Digest.to_hex
         (D.lane128_sub framing 0 (String.length framing))
     in
     Duck_fts.row_key_base
       [ D.Text "a"; D.Int 42L; D.Null; D.Text "";
         D.Int (-7L); D.Text "hello world" ]
     = expect "T1:a;I42;N;T0:;I-7;T11:hello world;"
     && Duck_fts.row_key_base [ D.Int Int64.min_int ]
        = expect "I-9223372036854775808;"
     && Duck_fts.row_key_base [] = expect "");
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
  Printf.printf "bench264 base_file_bytes=%d\n%!"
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
  (* decomposition probes *)
  ignore
    (bench_alloc "fold streaming count" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc _ -> acc + 1))));
  ignore
    (bench_alloc "fold+digest" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc row ->
                acc + String.length (Duck_fts.row_key_base row)))));
  let tokenizer =
    match Duck_fts.tokenizer_of_string "unicode61" with
    | Ok t -> t
    | Error e -> failwith e.D.message
  in

  let scratch = ref (Bytes.create 512) in
  ignore
    (bench_alloc "fold+digest_gen scratch" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc row ->
                acc
                + String.length
                    (Duck_fts.row_key_digest_gen scratch row)))));
  ignore
    (bench_alloc "fold+tokenize span count" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc row ->
                let n = ref acc in
                Duck_fts.tokenize_emit_span tokenizer
                  (match row with
                   | [ _; D.Text b; _ ] -> b
                   | _ -> "")
                  (fun _ -> incr n)
                  (fun _ _ _ _ _ -> incr n);
                !n))));

  ignore
    (bench_alloc "md5 230B x20000" 9 (fun () ->
         let b = Bytes.make 230 'x' in
         let acc = ref 0 in
         for _ = 1 to 20000 do
           acc := !acc + String.length (Digest.subbytes b 0 230)
         done;
         !acc));
  ignore
    (bench_alloc "lane64 230B x20000" 9 (fun () ->
         let b = String.make 230 'x' in
         let acc = ref 0L in
         for _ = 1 to 20000 do
           acc := Int64.logxor !acc (D.lane64_sub b 0 230)
         done;
         !acc));
  let all_rows =
    diec
      (D.fold_rows_classified edb "t" [] (fun acc row ->
           row :: acc))
    |> List.rev
  in
  ignore
    (bench_alloc "add_doc direct preloaded rows" 5 (fun () ->
         let idx =
           Duck_fts.empty_index ~docs_hint:n_rows
             ~postings_hint:n_rows "t_fts" "t" [ "body" ]
             tokenizer
         in
         idx.Duck_fts.rows_lazy <- true;
         idx.Duck_fts.build_hint <- n_rows;
         List.iteri
           (fun i row ->
             ignore
               (Duck_fts.add_doc idx
                  (Printf.sprintf "key%06d" i) i row [ 1 ]))
           all_rows;
         idx));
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
  ignore (bench_alloc "sync fresh (no encode/persist)" 5 sync_fresh);
  let built_idx = sync_fresh () in
  ignore
    (bench_alloc "encode blob" 9 (fun () ->
         Duck_fts.encode_index_blob built_idx));
  let build_ms =
    bench "fts embedded build+persist (fresh manager)" 5
      (fun () ->
        (try Unix.unlink (emb_file ^ ".ftsidx")
         with Unix.Unix_error _ -> ());
        let mgr = Duck_fts.create_manager emb_file in
        diec (Duck_fts.refresh mgr edb "t_fts"))
  in
  check "embedded build under 900ms (loose)" (build_ms < 900.0);
  Printf.printf "bench264 sidecar_bytes=%d\n%!"
    (Unix.stat (emb_file ^ ".ftsidx")).Unix.st_size;
  ignore
    (bench_alloc "load fresh 20k" 9 (fun () ->
         diec (D.load_classified duck_file)));


  let pmgr = Duck_fts.create_manager emb_file in
  ignore (diec (Duck_fts.refresh pmgr edb "t_fts"));
  ignore
    (bench_alloc "persist only (re-encode+write)" 9 (fun () ->
         Duck_fts.persist pmgr));
  ignore
    (bench_alloc "lookup_by 2000 keys fresh load" 5 (fun () ->
         let d = diec (D.load_classified duck_file) in
         for i = 0 to 1999 do
           ignore
             (diec
                (D.lookup_by_classified d "t" "id"
                   (D.Text (key_of i))))
         done));
  ignore
    (bench_alloc "delete_many_by_key 2000 replay-shape" 5 (fun () ->
         let d = diec (D.load_classified duck_file) in
         diec
           (D.delete_many_by_key_classified d "t" "id"
              (List.init 2000 (fun i -> D.Text (key_of i))))));

  ignore
    (bench_alloc "lookup_many_by 2000 keys fresh load" 5 (fun () ->
         let d = diec (D.load_classified duck_file) in
         diec
           (D.lookup_many_by_classified d "t" "id"
              (List.init 2000 (fun i -> D.Text (key_of i))))));
  (* GC-shape probes: helper runs 64k/20 *)
  let gc0 = Gc.get () in
  Gc.set { gc0 with Gc.minor_heap_size = 65536;
                     Gc.space_overhead = 20 };
  ignore (bench_alloc "sync fresh GC64k/20" 5 sync_fresh);
  ignore
    (bench_alloc "encode blob GC64k/20" 9 (fun () ->
         Duck_fts.encode_index_blob built_idx));
  ignore
    (bench "embedded build+persist GC64k/20" 5 (fun () ->
         (try Unix.unlink (emb_file ^ ".ftsidx")
          with Unix.Unix_error _ -> ());
         let mgr = Duck_fts.create_manager emb_file in
         diec (Duck_fts.refresh mgr edb "t_fts")));
  Gc.set { gc0 with Gc.minor_heap_size = 262144;
                     Gc.space_overhead = 80 };
  ignore (bench_alloc "sync fresh GC256k/80" 5 sync_fresh);
  Gc.set gc0;
  (* registry-commit shape: small insert + save (fsync) *)
  let commit_file = Filename.concat dir "commit.duck" in
  copy_file duck_file commit_file;
  let kdb = diec (D.load_classified commit_file) in
  let commit_ctr = ref 0 in
  ignore
    (bench "small insert+save fsync" 9 (fun () ->
         incr commit_ctr;
         must
           (D.insert_classified kdb "t"
              [ D.Text (Printf.sprintf "c%d" !commit_ctr);
                D.Text "x"; D.Int 1L ]);
         must (D.save_classified kdb commit_file)));
  (* reload tail shapes *)
  let tail_shape label build =
    let f = Filename.concat dir (label ^ ".duck") in
    copy_file duck_file f;
    let d = diec (D.load_classified f) in
    build d;
    must (D.save_classified d f);
    Printf.printf "bench264 %s file_bytes=%d\n%!" label
      (Unix.stat f).Unix.st_size;
    ignore
      (bench_alloc ("reload " ^ label) 9 (fun () ->
           diec (D.load_classified f)))
  in
  tail_shape "tail-insert2000" (fun d ->
      for i = 0 to 1999 do
        must (D.insert_classified d "t"
          [ D.Text (Printf.sprintf "y%08d" i);
            D.Text (body_of i); D.Int (Int64.of_int i) ])
      done);
  tail_shape "tail-delete2000" (fun d ->
      for i = 0 to 1999 do
        ignore (diec (D.delete_by_key_classified d "t" "id"
          (D.Text (key_of i))))
      done);

  tail_shape "tail-insdel2000" (fun d ->
      for i = 0 to 1999 do
        must (D.insert_classified d "t"
          [ D.Text (Printf.sprintf "y%08d" i);
            D.Text (body_of i); D.Int (Int64.of_int i) ])
      done;
      must (D.save_classified d
              (Filename.concat dir "tail-insdel2000.duck"));
      for i = 0 to 1999 do
        ignore (diec (D.delete_by_key_classified d "t" "id"
          (D.Text (Printf.sprintf "y%08d" i))))
      done);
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
  Printf.printf "bench264 churn_file_bytes=%d\n%!"
    (Unix.stat churn_file).Unix.st_size;
  let reload_ms =
    bench_alloc "reload after churn" 9 (fun () ->
        let db_re = diec (D.load_classified churn_file) in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count")
  in
  check "reload after churn under 120ms (loose)"
    (reload_ms < 120.0);
  (* helper spawn+load probe: fts-serve + ping *)
  let spawn_probe rep =
    let file = Filename.concat dir (Printf.sprintf "spawn%d.duck" rep) in
    copy_file duck_file file;
    let sock = Filename.concat dir (Printf.sprintf "spawn%d.sock" rep) in
    let t0 = Unix.gettimeofday () in
    let pid =
      Unix.create_process duck
        [| duck; "fts-serve"; file; sock |]
        Unix.stdin Unix.stdout Unix.stderr
    in
    let rec connect () =
      let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
      match Unix.connect fd (Unix.ADDR_UNIX sock) with
      | () -> fd
      | exception Unix.Unix_error _ ->
          (try Unix.close fd with Unix.Unix_error _ -> ());
          Unix.sleepf 0.001;
          connect ()
    in
    let fd = connect () in
    let t_connect = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Duck_serve.write_frame fd [ "1"; "ping" ];
    let _ = Duck_serve.read_frame fd in
    let t_ping = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Duck_serve.write_frame fd [ "2"; "ping" ];
    let _ = Duck_serve.read_frame fd in
    let t_ping2 = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf
      "bench264 helper-spawn rep=%d connect_ms=%.1f ping1_ms=%.1f ping2_ms=%.1f\n%!"
      rep t_connect t_ping t_ping2;
    Unix.close fd;
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    t_ping
  in
  ignore (List.map spawn_probe [ 0; 1; 2 ]);
  (* daemon delegated create x3 *)
  let spawn_daemon file sock env_extra =
    let env =
      Array.append (Unix.environment ())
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
    let pid = spawn_daemon file sock env_extra in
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
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Tcreate264ryw"; "Tzzcreate264 body";
                 "I3" ]);
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate264"; "10" ]
            with
            | Ok ("1" :: _) -> true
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
          Printf.printf
            "bench264 create-%s create_ms=%.1f daemon VmHWM=%sKiB helpers=%d helper_VmRSS=%dKiB helper_VmHWM=%dKiB tree_KiB=%d peak_tree_KiB=%d\n%!"
            tag create_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss helper_hwm
            (Option.value hwm ~default:0 + helper_rss)
            (Option.value hwm ~default:0 + helper_hwm);
          Duck_serve.close_client client;
          (created, search_ok, ryw_ok, create_ms, file)
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, false, 0.0, file)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let create_ons =
    List.map
      (fun rep ->
        create_run
          (Printf.sprintf "createon%d" rep)
          [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ])
      [ 0; 1; 2 ]
  in
  check "fts_create delegated + ryw exact x3"
    (List.for_all
       (fun (created, search_ok, ryw_ok, _, _) ->
         created = Ok [] && search_ok && ryw_ok)
       create_ons);
  Printf.printf "bench264 create-delegated median_ms=%.1f reps=3\n%!"
    (median (List.map (fun (_, _, _, ms, _) -> ms) create_ons));
  let kfile =
    match create_ons with
    | (_, _, _, _, f) :: _ -> f
    | [] -> failwith "no create run"
  in
  let kdb = diec (D.load_classified kfile) in
  check "acked fts_create survives kill -9"
    (match Duck_fts.defs kdb with
     | Ok defs -> List.exists (fun (n, _, _) -> n = "t_fts") defs
     | Error _ -> false);
  let kmgr = Duck_fts.create_manager kfile in
  check "acked ryw row searchable after kill -9"
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate264" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);

  (* ---- attached qualified snapshot reads ---- *)
  let qfile = Filename.concat dir "qual.duck" in
  copy_file duck_file qfile;
  let afile = Filename.concat dir "qual-att.duck" in
  let adb = D.open_db () in
  must (D.create_table_classified adb "u" [ "id"; "body" ]);
  must
    (D.insert_classified adb "u"
       [ D.Text "a1"; D.Text "attached body" ]);
  must (D.save_classified adb afile);
  let qsock = Filename.concat dir "qual.sock" in
  let qpid =
    spawn_daemon qfile qsock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists qsock));
  (match
     ( Duck_serve.connect_tagged qsock (Some qfile),
       Duck_serve.connect_tagged qsock (Some qfile) )
   with
   | Duck_serve.Connected c1, Duck_serve.Connected c2 ->
       ignore (Duck_serve.call c1 "ping" []);
       ignore (Duck_serve.call c2 "ping" []);
       check "attach ok"
         (Duck_serve.call c1 "attach" [ "aux"; afile; "rw" ]
          = Ok []);
       let qget c qualified key =
         Duck_serve.call c "row_get_qualified"
           [ qualified; "1"; "id"; "T" ^ key ]
       in
       check "qualified attached exact"
         (match qget c2 "aux.u" "a1" with
          | Ok ("1" :: _) -> true
          | _ -> false);
       (* ryw: acked attached write visible to snapshot *)
       ignore
         (Duck_serve.call c1 "row_put_qualified"
            [ "aux.u"; "Ta2"; "Tattached ryw" ]);
       check "qualified attached ryw exact"
         (match qget c2 "aux.u" "a2" with
          | Ok ("1" :: _) -> true
          | _ -> false);
       check "qualified attached list exact"
         (match
            Duck_serve.call c2 "row_list_qualified" [ "aux.u" ]
          with
          | Ok ("2" :: _) -> true
          | _ -> false);
       check "qualified unknown schema error exact"
         (match qget c2 "nope.u" "a1" with
          | Error e -> contains e.D.message "no such schema"
          | Ok _ -> false);
       check "qualified attached unknown table error exact"
         (match qget c2 "aux.nope" "a1" with
          | Error e -> contains e.D.message "no such table"
          | Ok _ -> false);
       (* hold the write lock in a transaction with an
          uncommitted attached write: attached reads
          answer from the snapshot mirror and hide it *)
       ignore (Duck_serve.call c1 "begin" [ "immediate" ]);
       ignore
         (Duck_serve.call c1 "row_put_qualified"
            [ "aux.u"; "Ta3"; "Ttxn attached" ]);
       let att_done = ref false in
       let att_ok = ref false in
       let _th =
         Thread.create
           (fun () ->
             (match qget c2 "aux.u" "a2" with
              | Ok ("1" :: _) -> att_ok := true
              | _ -> ());
             att_done := true)
           ()
       in
       check "qualified attached read bypasses writer lock"
         (wait_until ~timeout_s:3.0 (fun () -> !att_done)
          && !att_ok);
       check "qualified attached snapshot hides uncommitted"
         (match qget c2 "aux.u" "a3" with
          | Ok [ "0" ] -> true
          | _ -> false);
       ignore (Duck_serve.call c1 "commit" []);
       check "qualified attached sees committed txn row"
         (match qget c2 "aux.u" "a3" with
          | Ok ("1" :: _) -> true
          | _ -> false);
       ignore
         (bench "qualified attached get daemon" 15 (fun () ->
              qget c2 "aux.u" "a1"));
       check "detach ok"
         (Duck_serve.call c1 "detach" [ "aux" ] = Ok []);
       check "qualified detached schema error exact"
         (match qget c2 "aux.u" "a1" with
          | Error e -> contains e.D.message "no such schema"
          | Ok _ -> false);
       Duck_serve.close_client c1;
       Duck_serve.close_client c2
   | _ -> check "qual daemon connect" false);
  Unix.kill qpid Sys.sigkill;
  ignore (Unix.waitpid [] qpid);

  (* ---- batch keyed prepare semantics (>=32) ---- *)
  let bp_file = Filename.concat dir "batchprep.duck" in
  copy_file duck_file bp_file;
  let bp = diec (D.load_classified bp_file) in
  check "batch delete_many 2000 exact"
    (diec
       (D.delete_many_by_key_classified bp "t" "id"
          (List.init 2000 (fun i -> D.Text (key_of i))))
     = 2000
     && D.table_row_count bp "t" = n_rows - 2000);
  let bp2 = diec (D.load_classified bp_file) in
  check "batch delete missing key error exact"
    (match
       D.delete_many_by_key_classified bp2 "t" "id"
         (List.init 100 (fun i ->
              D.Text
                (if i = 50 then "missing-key" else key_of i)))
     with
     | Error e ->
         contains e.D.message "keyed update: no row in t"
     | Ok _ -> false);
  check "batch delete duplicate key error exact"
    (match
       D.delete_many_by_key_classified bp2 "t" "id"
         (List.init 100 (fun i -> D.Text (key_of (i / 2))))
     with
     | Error e ->
         contains e.D.message "duplicate key in keyed batch"
     | Ok _ -> false);
  check "batch update_many 100 exact"
    (diec
       (D.update_many_by_key_classified bp2 "t" "id"
          (List.init 100 (fun i ->
               ( D.Text (key_of i),
                 fun row ->
                   match row with
                   | [ id; _; n ] ->
                       [ id; D.Text "zzbatchprep264"; n ]
                   | _ -> row ))))
     = 100
     && (match
           D.lookup_by_classified bp2 "t" "id"
             (D.Text (key_of 42))
         with
         | Ok [ [ _; D.Text b; _ ] ] -> b = "zzbatchprep264"
         | _ -> false));
  (* non-unique key column: batch path count error *)
  let nu_file = Filename.concat dir "nonuniq.duck" in
  let nudb = D.open_db () in
  must (D.create_table_classified nudb "t" [ "id"; "body" ]);
  (match D.create_index nudb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to 199 do
    must
      (D.insert_classified nudb "t"
         [ D.Text (Printf.sprintf "d%d" (i mod 50));
           D.Text "x" ])
  done;
  must (D.save_classified nudb nu_file);
  let nudb2 = diec (D.load_classified nu_file) in
  check "batch delete non-unique key error exact"
    (match
       D.delete_many_by_key_classified nudb2 "t" "id"
         (List.init 40 (fun i ->
              D.Text (Printf.sprintf "d%d" i)))
     with
     | Error e ->
         contains e.D.message "key matches 4 rows in t"
     | Ok _ -> false);

  (* ---- sync_snapshot_attachments unit ---- *)
  let gen_db = diec (D.load_classified duck_file) in
  let mount_plain =
    { D.att_name = "aux"; D.att_path = afile;
      D.att_read_only = true;
      D.att_snap_path = None }
  in
  check "sync mirror plaintext mount"
    (D.sync_snapshot_attachments gen_db [ mount_plain ]
     && D.qualified_table_row_count gen_db "aux.u" = Some 3
     && D.qualified_table_row_count gen_db "main.t"
        = Some n_rows
     && D.qualified_table_row_count gen_db "nope.u" = None);
  check "sync mirror drop mount"
    (D.sync_snapshot_attachments gen_db []
     && D.qualified_table_row_count gen_db "aux.u" = None);
  let sealed_aux = Filename.concat dir "aux-sealed.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some "synthetic-passphrase-264")
       ~machine_id:None ~iters:1000 afile sealed_aux
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  check "sync mirror sealed mount refused to locked path"
    (not
       (D.sync_snapshot_attachments gen_db
          [ { mount_plain with D.att_path = sealed_aux } ]));
  let intent_path = afile ^ ".duck-txn" in
  let oc = open_out_bin intent_path in
  output_string oc "synthetic intent marker";
  close_out oc;
  check "sync mirror intent pending refused"
    (not (D.sync_snapshot_attachments gen_db [ mount_plain ]));
  Unix.unlink intent_path;
  check "sync mirror recovers after intent cleared"
    (D.sync_snapshot_attachments gen_db [ mount_plain ]);
  Printf.printf "phase264 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
