(* Phase 254: snapshot-generation daemon reads,
   DUCKFTS6 compact sidecar with trust fast path and
   lazy postings, materialized de-materialization on
   keyed batches, journal replay keyed coalescing.
   Same synthetic 20000-row shape as phase251-253
   (id index, ~200B bodies, FTS on body); bench254
   lines are median-of-reps, checks are semantic /
   loose only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe test/test_duck_phase254.exe *)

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
      (Printf.sprintf "duck254-%s-%d" label (Unix.getpid ()))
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

let vmhwm_kib pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    String.split_on_char '\n' status
    |> List.find_map (fun line ->
           if contains line "VmHWM:" then
             match String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "" && x <> "\t") with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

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
  Printf.printf "bench254 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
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
  check "docs phase254 section present"
    (contains duck_doc "第二百五十四阶段");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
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
  (match
     Duck_fts.create_with_tokenizer db "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "fts create");
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  check "duck row count" (D.table_row_count db "t" = n_rows);

  (* ---- DUCKFTS6 sidecar + trust + lazy postings ---- *)
  let phrase = "\"database cache\"" in
  let mgr = Duck_fts.create_manager duck_file in
  let search q limit =
    match Duck_fts.search_weighted mgr db "t_fts" q limit [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let first_hits = search phrase 100 in
  check "fts phrase count" (List.length first_hits = 100);
  let sidecar = read_file (duck_file ^ ".ftsidx") in
  check "sidecar magic DUCKFTS6"
    (String.length sidecar > 9
     && String.sub sidecar 0 9 = "DUCKFTS6\n");
  Printf.printf "bench254 sidecar bytes=%d\n%!"
    (String.length sidecar);
  check "sidecar compact under 3MiB"
    (String.length sidecar < 3 * 1024 * 1024);
  (* stats terms counts lazy directory tokens too *)
  (match Duck_fts.stats mgr db "t_fts" with
   | Ok st ->
       check "fts stats docs/terms exact"
         (st.Duck_fts.docs = n_rows
          && st.Duck_fts.terms = n_rows + 10)
   | Error _ -> check "fts stats docs/terms exact" false);
  (* embedded first: new manager each rep, trust path *)
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let emb_first () =
    let dbf = diec (D.load_classified duck_file) in
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file dbf
        "t_fts" phrase 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  check "embedded first hits equal manager"
    (emb_first () = first_hits);
  ignore (bench "fts embedded first phrase" 5 emb_first);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";
  let emb_search q =
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file db
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  ignore (emb_search phrase);
  ignore
    (bench "fts embedded repeat phrase" 15 (fun () ->
         emb_search phrase));
  check "embedded prefix count (lazy directory)"
    (List.length (emb_search "data*") = 100);
  check "embedded NEAR count"
    (List.length (emb_search "NEAR(database cache, 2)") = 100);
  check "embedded unknown term empty"
    (emb_search "zznope254" = []);
  check "embedded phrase stable after lazy shapes"
    (emb_search phrase = first_hits);
  (* trust invalidation: another writer changes the
     file; a fresh embedded search must see it *)
  let wdb = diec (D.load_classified duck_file) in
  must
    (D.insert_classified wdb "t"
       [ D.Text "unique254"; D.Text "zzunique254 token";
         D.Int 999999L ]);
  must (D.save_classified wdb duck_file);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let emb_fresh q =
    let dbf = diec (D.load_classified duck_file) in
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file dbf
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  check "trust invalidated by file change (unique visible)"
    (List.length (emb_fresh "zzunique254") = 1);
  let wdb = diec (D.load_classified duck_file) in
  ignore
    (diec
       (D.delete_by_key_classified wdb "t" "id"
          (D.Text "unique254")));
  must (D.save_classified wdb duck_file);
  check "trust invalidated again (unique gone)"
    (emb_fresh "zzunique254" = []);
  check "phrase exact after trust churn"
    (emb_fresh phrase = first_hits);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";

  (* ---- materialized de-materialization ---- *)
  let mdb = diec (D.load_classified duck_file) in
  ignore (diec (D.select_all_classified mdb "t"));
  check "table materialized after select_all"
    (D.table_materialized mdb "t");
  ignore
    (bench "materialized update_by_key x100" 5 (fun () ->
         for i = 0 to 99 do
           ignore
             (diec
                (D.update_by_key_classified mdb "t" "id"
                   (D.Text (key_of (i * 199 mod n_rows)))
                   (fun row ->
                     match row with
                     | [ id; body; D.Int n ] ->
                         [ id; body; D.Int (Int64.add n 1L) ]
                     | r -> r)))
         done));
  check "de-materialized after keyed update"
    (not (D.table_materialized mdb "t"));
  check "materialized update applied"
    (match
       diec (D.lookup_by_classified mdb "t" "id" (D.Text (key_of 0)))
     with
     | [ [ _; _; D.Int n ] ] -> n >= 5L
     | _ -> false);
  ignore
    (diec
       (D.delete_by_key_classified mdb "t" "id"
          (D.Text (key_of 0))));
  check "keyed delete after de-materialize"
    (D.table_row_count mdb "t" = n_rows - 1
     && diec (D.lookup_by_classified mdb "t" "id" (D.Text (key_of 0)))
        = []);
  check "order preserved after de-materialize"
    (match diec (D.select_all_classified mdb "t") with
     | [ D.Text k1; _; _ ] :: [ D.Text k2; _; _ ] :: _ ->
         k1 = key_of 1 && k2 = key_of 2
     | _ -> false);
  must (D.save_classified mdb duck_file);
  let mdb2 = diec (D.load_classified duck_file) in
  check "de-materialized writes persisted"
    (D.table_row_count mdb2 "t" = n_rows - 1);

  (* ---- journal replay coalescing (churn shape) ---- *)
  let churn_file = Filename.concat dir "churn.duck" in
  let cdb = diec (D.load_classified duck_file) in
  must (D.save_classified cdb churn_file);
  let cdb = diec (D.load_classified churn_file) in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must
        (D.insert_classified cdb "t"
           [ D.Text (Printf.sprintf "y%08d" i);
             D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified cdb churn_file);
    for i = 0 to 1999 do
      ignore
        (diec
           (D.delete_by_key_classified cdb "t" "id"
              (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified cdb churn_file)
  done;
  check "churn rows restored"
    (D.table_row_count cdb "t" = n_rows - 1);
  ignore
    (bench "reload after churn" 7 (fun () ->
         let db_re = diec (D.load_classified churn_file) in
         if D.table_row_count db_re "t" <> n_rows - 1 then
           failwith "reload count"));
  let db_re = diec (D.load_classified churn_file) in
  check "churn journal frames counted"
    (fst (D.journal_stats db_re) = 8000);
  check "churn deleted rows gone after replay"
    (diec
       (D.lookup_by_classified db_re "t" "id"
          (D.Text "y00000042"))
     = []);
  check "churn sample cell after replay"
    (match
       diec
         (D.lookup_by_classified db_re "t" "id"
            (D.Text (key_of 777)))
     with
     | [ [ D.Text _; D.Text b; D.Int 777L ] ] -> b = body_of 777
     | _ -> false);
  (* coalesced replay: same key updated twice in one
     batch frame must not refuse as duplicate *)
  let dup_file = Filename.concat dir "dup.duck" in
  let ddb = diec (D.load_classified duck_file) in
  must (D.save_classified ddb dup_file);
  let ddb = diec (D.load_classified dup_file) in
  for v = 1 to 3 do
    ignore
      (diec
         (D.update_by_key_classified ddb "t" "id"
            (D.Text (key_of 5))
            (fun row ->
              match row with
              | [ id; body; _ ] ->
                  [ id; body; D.Int (Int64.of_int (5000 + v)) ]
              | r -> r)))
  done;
  must (D.save_classified ddb dup_file);
  let ddb2 = diec (D.load_classified dup_file) in
  check "same-key updates in one frame replay in order"
    (match
       diec
         (D.lookup_by_classified ddb2 "t" "id"
            (D.Text (key_of 5)))
     with
     | [ [ _; _; D.Int 5003L ] ] -> true
     | _ -> false);

  (* ---- snapshot refresh unit ---- *)
  let snap_file = Filename.concat dir "snap.duck" in
  let sdb = diec (D.load_classified duck_file) in
  must (D.save_classified sdb snap_file);
  let gen = diec (D.load_classified snap_file) in
  let wdb = diec (D.load_classified snap_file) in
  must
    (D.insert_classified wdb "t"
       [ D.Text "snap254"; D.Text "snapshot body"; D.Int 1L ]);
  must (D.save_classified wdb snap_file);
  check "refresh advances generation"
    (D.refresh_snapshot_classified gen snap_file = Ok true
     && List.length
          (diec
             (D.lookup_by_classified gen "t" "id"
                (D.Text "snap254")))
        = 1);
  check "refresh current is no-op true"
    (D.refresh_snapshot_classified gen snap_file = Ok true);
  (* replace the file by rename: refresh must refuse *)
  let repl_file = Filename.concat dir "repl.duck" in
  let rdb = diec (D.load_classified snap_file) in
  must (D.save_classified rdb repl_file);
  Unix.rename repl_file snap_file;
  check "refresh refuses renamed file"
    (D.refresh_snapshot_classified gen snap_file = Ok false);

  (* ---- daemon: snapshot reads, mixed, txn, FTS ---- *)
  let spawn_daemon ?env_extra file sock =
    let env =
      Array.append (Unix.environment ())
        (Array.of_list (Option.value env_extra ~default:[]))
    in
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |] env Unix.stdin
      Unix.stdout Unix.stderr
  in
  let dsock = Filename.concat dir "daemon254.sock" in
  let dpid = spawn_daemon duck_file dsock in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dsock));
  (match Duck_serve.connect_tagged dsock (Some duck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let row_get c k =
         Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ k ]
       in
       (* read-your-writes through the snapshot *)
       (match
          Duck_serve.call client "row_put"
            [ "t"; "Tryw254"; "Tread your writes body"; "I7" ]
        with
        | Ok _ -> check "daemon row_put ack" true
        | Error _ -> check "daemon row_put ack" false);
       check "snapshot read-your-writes"
         (match row_get client "ryw254" with
          | Ok (_ :: _) -> true
          | _ -> false);
       (* transaction isolation: uncommitted write is
          invisible to a snapshot reader on another
          connection, visible after commit *)
       (match
          Duck_serve.connect_tagged dsock (Some duck_file)
        with
        | Duck_serve.Connected other ->
            ignore (Duck_serve.call client "begin" [ "immediate" ]);
            ignore
              (Duck_serve.call client "row_put"
                 [ "t"; "Ttxn254"; "Ttxn body"; "I8" ]);
            check "snapshot reader sees pre-txn state"
              (match row_get other "txn254" with
               | Ok [ "0"; _ ] | Ok [ "0" ] -> true
               | Ok fields ->
                   not (List.exists (fun f -> contains f "txn254") fields)
               | Error _ -> false);
            ignore (Duck_serve.call client "commit" []);
            check "snapshot reader sees committed txn"
              (match row_get other "txn254" with
               | Ok fields ->
                   List.exists (fun f -> contains f "txn254") fields
               | Error _ -> false);
            Duck_serve.close_client other
        | _ -> check "daemon second connect" false);
       (* daemon FTS + RSS *)
       (match
          Duck_serve.call client "fts_search"
            [ "t_fts"; phrase; "100" ]
        with
        | Ok _ -> check "daemon fts_search ok" true
        | Error _ -> check "daemon fts_search ok" false);
       ignore
         (bench "daemon fts_search limit100 x20" 5 (fun () ->
              for _ = 1 to 20 do
                match
                  Duck_serve.call client "fts_search"
                    [ "t_fts"; phrase; "100" ]
                with
                | Ok _ -> ()
                | Error e -> failwith e.D.message
              done));
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf
              "bench254 daemon after-fts VmHWM %dKiB\n%!" kib;
            check "daemon after-fts VmHWM under 96MiB"
              (kib < 96 * 1024)
        | None -> check "daemon VmHWM readable" false);
       (* mixed 4 readers x200 + 2 writers x50 *)
       let lat_file tag w =
         Filename.concat dir (Printf.sprintf "lat-%s-%d.txt" tag w)
       in
       let write_lats tag w lats =
         let oc = open_out (lat_file tag w) in
         List.iter (fun ms -> Printf.fprintf oc "%.3f\n" ms) lats;
         close_out oc
       in
       let read_lats tag n =
         let all = ref [] in
         for w = 0 to n - 1 do
           (try
              let ic = open_in (lat_file tag w) in
              (try
                 while true do
                   all := float_of_string (input_line ic) :: !all
                 done
               with End_of_file -> close_in ic)
            with Sys_error _ -> ())
         done;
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
       let fork_clients n f =
         let t0 = Unix.gettimeofday () in
         let pids =
           List.init n (fun w ->
               match Unix.fork () with
               | 0 ->
                   (match
                      Duck_serve.connect_tagged dsock
                        (Some duck_file)
                    with
                    | Duck_serve.Connected c ->
                        let ok = f w c in
                        Duck_serve.close_client c;
                        exit (if ok then 0 else 1)
                    | _ -> exit 2)
               | pid -> pid)
         in
         let ok =
           List.for_all
             (fun pid ->
               match Unix.waitpid [] pid with
               | _, Unix.WEXITED 0 -> true
               | _ -> false)
             pids
         in
         (ok, (Unix.gettimeofday () -. t0) *. 1000.0)
       in
       List.iter
         (fun rep ->
           let rtag = Printf.sprintf "mixedr-%d" rep in
           let wtag = Printf.sprintf "mixedw-%d" rep in
           let ok_m, wall_m =
             fork_clients 6 (fun w c ->
                 let ok = ref true in
                 let lats = ref [] in
                 if w < 4 then begin
                   for i = 0 to 199 do
                     let t0 = Unix.gettimeofday () in
                     (match
                        row_get c
                          (key_of ((w * 200 + i) * 37 mod 10000))
                      with
                      | Ok _ -> ()
                      | Error _ -> ok := false);
                     lats :=
                       (Unix.gettimeofday () -. t0) *. 1000.0
                       :: !lats
                   done;
                   write_lats rtag w !lats
                 end
                 else begin
                   for i = 0 to 49 do
                     let t0 = Unix.gettimeofday () in
                     (match
                        Duck_serve.call c "row_put"
                          [ "t";
                            "T"
                            ^ Printf.sprintf "m%d-%d-%d" rep
                                (w - 4) i;
                            "Tconcurrent write body";
                            "I" ^ string_of_int i ]
                      with
                      | Ok _ -> ()
                      | Error _ -> ok := false);
                     lats :=
                       (Unix.gettimeofday () -. t0) *. 1000.0
                       :: !lats
                   done;
                   write_lats wtag (w - 4) !lats
                 end;
                 !ok)
           in
           let n_m, m50, m95, mmax = read_lats rtag 4 in
           let _n_w, mw50, mw95, mwmax = read_lats wtag 2 in
           Printf.printf
             "bench254 mixed rep%d wall_ms=%.1f reader n=%d \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f writer \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
             rep wall_m n_m m50 m95 mmax mw50 mw95 mwmax ok_m;
           check
             (Printf.sprintf "mixed rep%d acked" rep)
             (ok_m && n_m = 800);
           check
             (Printf.sprintf
                "mixed rep%d reader p95 under 25ms" rep)
             (m95 < 25.0);
           check
             (Printf.sprintf
                "mixed rep%d writer max under 400ms" rep)
             (mwmax < 400.0))
         [ 0; 1 ];
       (* kill -9 durability: acked write survives *)
       (match
          Duck_serve.call client "row_put"
            [ "t"; "Tkill254"; "Tkill body"; "I9" ]
        with
        | Ok _ -> check "kill-9 setup write ack" true
        | Error _ -> check "kill-9 setup write ack" false);
       Duck_serve.close_client client;
       Unix.kill dpid Sys.sigkill;
       ignore (Unix.waitpid [] dpid);
       let kdb = diec (D.load_classified duck_file) in
       check "acked write survives kill -9"
         (List.length
            (diec
               (D.lookup_by_classified kdb "t" "id"
                  (D.Text "kill254")))
          = 1)
   | _ -> check "daemon connect" false);

  (* checkpoint pressure: snapshot rename under
     sustained writes; reads stay exact after *)
  let ck_file = Filename.concat dir "ck.duck" in
  let ckdb = diec (D.load_classified duck_file) in
  must (D.save_classified ckdb ck_file);
  let cksock = Filename.concat dir "ck.sock" in
  let ckpid =
    spawn_daemon
      ~env_extra:[ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
      ck_file cksock
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists cksock));
  (match Duck_serve.connect_tagged cksock (Some ck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let ok = ref true in
       let lats = ref [] in
       for i = 0 to 599 do
         let t0 = Unix.gettimeofday () in
         (match
            Duck_serve.call client "row_put"
              [ "t"; "T" ^ Printf.sprintf "ck-%d" i;
                "Tcheckpoint pressure body padding padding";
                "I" ^ string_of_int i ]
          with
          | Ok _ -> ()
          | Error _ -> ok := false);
         lats := (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats;
         if i mod 50 = 0 then
           (match
              Duck_serve.call client "row_get"
                [ "t"; "1"; "id"; "T" ^ Printf.sprintf "ck-%d" i ]
            with
            | Ok fields
              when List.exists
                     (fun f -> contains f (Printf.sprintf "ck-%d" i))
                     fields ->
                ()
            | _ -> ok := false)
       done;
       let a = Array.of_list (List.sort compare !lats) in
       Printf.printf
         "bench254 checkpoint-pressure single x600 \
          p50_ms=%.3f p95_ms=%.3f max_ms=%.3f\n%!"
         a.(300) a.(570) a.(599);
       check "checkpoint-pressure writes+reads acked" !ok;
       Unix.sleepf 1.0;
       check "row_get after checkpoint actions"
         (match
            Duck_serve.call client "row_get"
              [ "t"; "1"; "id"; "Tck-599" ]
          with
          | Ok fields ->
              List.exists (fun f -> contains f "ck-599") fields
          | Error _ -> false);
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "checkpoint daemon connect" false);
  ignore (Unix.waitpid [] ckpid);
  let ckdb2 = diec (D.load_classified ck_file) in
  check "checkpoint-pressure sample row persisted"
    (List.length
       (diec (D.lookup_by_classified ckdb2 "t" "id" (D.Text "ck-777")))
     = 0
     && List.length
          (diec
             (D.lookup_by_classified ckdb2 "t" "id"
                (D.Text "ck-599")))
        = 1);

  (* daemon-alone RSS budget guard (small fixture) *)
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "t" [ "id"; "body" ]);
  for i = 0 to 99 do
    must
      (D.insert_classified sdb "t"
         [ D.Text (key_of i); D.Text (body_of i) ])
  done;
  must (D.save_classified sdb small_file);
  let ssock = Filename.concat dir "small.sock" in
  let spid = spawn_daemon small_file ssock in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ssock));
  (match Duck_serve.connect_tagged ssock (Some small_file) with
   | Duck_serve.Connected c ->
       ignore (Duck_serve.call c "ping" []);
       (match vmhwm_kib spid with
        | Some kib ->
            Printf.printf
              "bench254 daemon small idle VmHWM %dKiB\n%!" kib;
            check "daemon small idle under 5248KiB budget"
              (kib < 5248)
        | None -> check "daemon small VmHWM readable" false);
       ignore (Duck_serve.call c "shutdown" []);
       Duck_serve.close_client c
   | _ -> check "daemon small connect" false);
  ignore (Unix.waitpid [] spid);

  Printf.printf "phase254 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
